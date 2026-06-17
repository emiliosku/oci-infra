# Agent Instructions — OCI Infrastructure

This repository manages the Docker Compose deployment stack for all backends running on the OCI ARM instance.

## Architecture

Single-host Docker Compose with 6+ containers behind a Caddy reverse proxy. All backends share a PostgreSQL 16 container with separate databases. Read `README.md` for the full architecture diagram.

## Key Files

| File | Purpose |
|------|---------|
| `docker-compose.yml` | Main service definitions, networks, volumes |
| `caddy/Caddyfile` | Reverse proxy routes for all backends |
| `postgres/init-dbs.sh` | Creates PG users + databases on first init |
| `.env` | PostgreSQL passwords (gitignored, never commit) |
| `secrets/*.env` | Per-backend environment (gitignored, never commit) |
| `scripts/` | Backup, deploy, redeploy, registration scripts |

## Before Making Changes

1. Read `docker-compose.yml` and `caddy/Caddyfile` to understand current routing
2. Check which services depend on which (depends_on, healthchecks)
3. Never commit `.env` or `secrets/*.env` files

## Adding a New Backend

1. Run `./scripts/register-backend.sh --name <name> --port <port> --route <route> [--pg-db <db>]`
2. Follow printed instructions to add service block, Caddy route, PG database, and env file
3. Build and start: `docker compose build <name> && docker compose up -d <name>`
4. Reload Caddy: `docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile`

## Redeploying

```bash
./scripts/redeploy.sh <service-name>
```

This builds the Docker image, restarts the container, and waits for it to become healthy.

## Backups

Backups are `pg_dump` from the container, gzip-compressed, optionally age-encrypted. All three databases are dumped.

```bash
./scripts/backup.sh          # dump all databases
./scripts/restore-drill.sh  # verify backup integrity
```

## Security

- `.env` and `secrets/*.env` contain real passwords — **never commit them**
- TLS private key (`caddy/certs/pokebinder.key`) should be mode 640
- Only ports 22, 80, 443 should be open externally
- Backend containers must not expose ports to the host directly