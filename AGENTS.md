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

Each app repo has a single `build.yml` workflow with a gated pipeline:

```
validate → build (Docker image) → deploy (SSH + restart + Caddy reload)
```

**Deploy only runs if validate passes.** This replaces branch protection (not available on free GitHub accounts for private repos).

### Pipeline stages

| Stage | What it does |
|-------|-------------|
| `validate` | Lint, typecheck, tests, coverage — must all pass |
| `build` | Builds JAR/binary, builds Docker image for `linux/arm64`, pushes to GHCR |
| `deploy` | SSHs into server, `docker compose pull`, `docker compose up -d`, reloads Caddy |

On push/merge to the default branch, the full pipeline runs. On PRs, validate + build run but push & deploy are skipped.

### Images are built for ARM64

The server runs on OCI ARM instances (aarch64). Images are built with `platforms: linux/arm64` via QEMU emulation in GitHub Actions. All base images must support ARM64.

### Required GitHub Secrets (per repo)

| Secret | Value |
|--------|-------|
| `SSH_HOST` | `143.47.38.215` |
| `SSH_USER` | `ubuntu` |
| `SSH_KEY` | Private key at `~/.ssh/ci-deploy` on this server |

The `GITHUB_TOKEN` needs **Read and write permissions** under:  
`Settings → Actions → General → Workflow permissions`

### App Repos & GHCR Images

| Repo | Image(s) | Default branch | CI gating |
|------|----------|----------------|-----------|
| `emiliosku/poke-battles` | `poke-battles-api`, `poke-battles-showdown` | `main` | Ruff lint + format, mypy strict, pytest + coverage |
| `emiliosku/AhoyApp` | `ahoyapp-backend` | `master` | Backend unit tests, Kover coverage (60%) |
| `emiliosku/pokedex` | `pokebinder-backend` | `main` | Backend unit tests, Kover coverage |

## Checking Build Status

**Use the `gh` CLI to inspect pipeline runs and job logs.** It authenticates with the repo's `GITHUB_TOKEN`, which sidesteps the 60 req/hr unauthenticated rate limit on `api.github.com` and is the only way to fetch job logs (unauthenticated requests return 403). Polling `curl https://api.github.com/...` in a loop burns the quota in a couple of minutes — each `runs`/`jobs` call plus any nested `Link`-header follow-up costs 1–3 requests — and then you're locked out for an hour.

```sh
gh run list --workflow build.yml --limit 5
gh run view <run-id> --json status,conclusion,headSha,createdAt
gh run watch <run-id>                # blocks until the run completes
gh api repos/:owner/:repo/actions/runs/<run-id>/jobs --jq '.jobs[] | "\(.name) \(.conclusion)"'
gh run view <run-id> --log-failed    # only the failing steps
```

If `gh` is unavailable, `curl` with a `GITHUB_TOKEN` set in the environment (`curl -H "Authorization: token $GITHUB_TOKEN" ...`) is the next-best option. Save the token in `~/.config/gh/hosts.yml` or export it before long polling loops.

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