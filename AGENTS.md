# Agent Instructions — OCI Infrastructure

This repo is checked out on the server at `/home/ubuntu/oci-infra` and drives
every app hosted there. Read `README.md` first.

## Model

- One folder per app in `apps/<app>/`, each its own compose project (`-p <app>`).
- `core` (Caddy + PostgreSQL) owns the `edge` and `db` networks.
- Always go through `bin/infra`; never call `docker compose` from the repo root
  (there is no root compose file on purpose). For ad-hoc commands use
  `bin/infra compose <app|core> <args>`.

## Rules

- Never commit `secrets/*`, `state/`, `backups/`, `data/` or `core/certs/` (old legacy-site key, no longer used).
- Don't publish host ports from app containers; route through `site.caddy`.
- Service names must start with the app name (shared networks resolve by name).
- Every service needs a healthcheck; `infra deploy` waits for it.
- Images must be `linux/arm64`.
- Changing `secrets/caddy.env` or `infra.conf` needs `bin/infra up core` (recreates Caddy);
  changing any `*.caddy` file only needs `bin/infra reload`.
- Changes made on the server (`infra new`, `infra remove`) must be committed
  and pushed from the server checkout, so git stays the source of truth.

## Checking app CI

Use the `gh` CLI (authenticated) rather than unauthenticated `curl` against the
API, which hits the 60 req/h limit quickly:

```sh
gh run list -R emiliosku/<repo> --workflow build.yml --limit 5
gh run view <run-id> -R emiliosku/<repo> --log-failed
```
