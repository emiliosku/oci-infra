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

## CI/CD Pipeline

Images are built by GitHub Actions and pushed to GHCR (`ghcr.io/emiliosku/*`). On push to the default branch, the workflow:

1. Builds the Docker image(s)
2. Pushes to GHCR
3. SSHs into this server and runs `docker compose pull && docker compose up -d` for the affected service

### Required GitHub Secrets (per repo)

| Secret | Value |
|--------|-------|
| `SSH_HOST` | `143.47.38.215` |
| `SSH_USER` | `ubuntu` |
| `SSH_KEY` | Private key at `~/.ssh/ci-deploy` on this server |

The `GITHUB_TOKEN` needs **Read and write permissions** under:  
`Settings → Actions → General → Workflow permissions`

### App Repos & GHCR Images

| Repo | Image(s) | Branch |
|------|----------|--------|
| `emiliosku/poke-battles` | `poke-battles-api`, `poke-battles-showdown` | `main` |
| `emiliosku/AhoyApp` | `ahoyapp-backend` | `master` |
| `emiliosku/pokedex` | `pokebinder-backend` | `main` |

## Adding a New Backend

1. Run `./scripts/register-backend.sh --name <name> --port <port> --route <route> [--pg-db <db>]`
2. Follow printed instructions to add service block, Caddy route, PG database, env file, and CI workflow
3. Update `scripts/pull-and-restart.sh` if needed
4. Reload Caddy: `docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile`

## Redeploying

### Manual (from server CLI)

```bash
./scripts/redeploy.sh <service-name>
```

This pulls the latest image from GHCR, restarts the container, and waits for it to become healthy.

### CI-triggered (automatic)

Push to the default branch of the app repo. The CI workflow builds, pushes to GHCR, then SSHs into this server and redeploys.

### Full stack update

```bash
sudo ./scripts/pull-and-restart.sh
```

Pulls all images and restarts all services on this server.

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