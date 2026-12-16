# OCI Infrastructure

Hosts several independent apps on one Oracle Cloud ARM instance
(`ubuntu@143.47.38.215`, 4 OCPU / 24 GB, arm64). Each app is a folder under
`apps/` and runs as **its own compose project**, so deploying, stopping or
removing one app never restarts another. Everything is driven by `bin/infra`.

```
                    Internet :443
                         │
        ┌────────────────┴──────────────────┐
        │ core: Caddy                        │  <host>.143-47-38-215.sslip.io → public TLS (automatic)
        │  apps/*/site.caddy  apps/*/legacy  │  https://143.47.38.215/<path>  → legacy, self-signed
        └────────────────┬──────────────────┘
                 network │ edge
   ┌──────────┬──────────┼────────────┬─────────────┐
   pokebinder  ahoyapp   poke-battles  valkyrie      (each its own compose project)
   └──────────┴────┬─────┴──────┘
           network │ db
        core: PostgreSQL 16 (one database + role per app)
```

| App | Repo | URL | Legacy (IP) route |
|---|---|---|---|
| `pokebinder` | `emiliosku/pokedex` | https://pokebinder.143-47-38-215.sslip.io | `/api/*`, `/health` |
| `ahoyapp` | `emiliosku/AhoyApp` | https://ahoy.143-47-38-215.sslip.io | `/ahoy/*` |
| `poke-battles` | `emiliosku/poke-battles` | https://battles.143-47-38-215.sslip.io | `/poke-battles/*` |
| `valkyrie` | `emiliosku/valkyrie` (`feature/mom-ai-author`) | https://valkyrie.143-47-38-215.sslip.io (basic auth) | `/valkyrie/*` |

[sslip.io](https://sslip.io) resolves `<anything>.143-47-38-215.sslip.io` to the
server IP, so no DNS setup is needed. To move to a real domain, point a wildcard
record at the IP and change `BASE_DOMAIN` in `infra.conf`. Caddy reads
`infra.conf` (and `secrets/caddy.env`) only when its container is created, so
apply changes with `bin/infra up core`; `bin/infra reload` is not enough.

## Layout

```
infra.conf                 host settings (BASE_DOMAIN, registry, backup retention)
bin/infra                  the CLI — run `bin/infra help`
core/compose.yml           Caddy + PostgreSQL; creates the `edge` and `db` networks
core/Caddyfile             imports apps/*/site.caddy and apps/*/legacy.caddy (the
                           bare-IP site gets its cert from Caddy's internal CA)
apps/<app>/app.conf        HOST, DB, DATA_DIRS / CACHE_DIRS (+ DATA_OWNER uid:gid), HEALTH_PATH,
                           IMAGES; hub directory keys TITLE, REPO, BRANCH, APK, LINKS
apps/<app>/compose.yml     the app's services; images come from ${IMAGE_<SERVICE>}
apps/<app>/site.caddy      <host>.{$BASE_DOMAIN} { ... }
apps/<app>/legacy.caddy    optional path routes on the bare IP for old clients
apps/<app>/secrets.env.example
templates/app/             scaffold used by `infra new`
ci/                        build runners for private repos: `ci` user, rootless Docker, caps
                           (see ci/README.md)
.github/workflows/deploy.yml   reusable deploy job called by every app repo
.github/workflows/hub-publish.yml, hub-pr-closed.yml   publish builds to / clean up the hub

secrets/<app>.env  secrets/core.env  secrets/caddy.env  secrets/backup-key.txt   (gitignored)
state/<app>.lock   state/history/<app>/*.lock               (pinned digests, + # rev= / # deployed=)
backups/           data/<app>/                                                   (gitignored)
```

## Everyday commands

```bash
bin/infra status                 # every project, container health, HTTPS check per app
bin/infra deploy pokebinder      # pull :latest, pin its digest, start, wait healthy
bin/infra rollback pokebinder    # back to the previous pinned digests
bin/infra logs poke-battles -f --tail 100
bin/infra backup                 # nightly via cron; dumps every app DB + DATA_DIRS
bin/infra restore-drill          # restore the latest backup into scratch DBs
```

## Add an app

1. Make sure the image is published for `linux/arm64` (e.g. `ghcr.io/emiliosku/myapp`).
2. On the server:
   ```bash
   bin/infra new myapp --image ghcr.io/emiliosku/myapp --port 8080 --db --health /health
   ```
   This writes `apps/myapp/`, creates the `myapp` database/role (password in
   `secrets/myapp.env` as `DB_PASSWORD`, `DATABASE_URL` wired in compose),
   deploys it and reloads Caddy. It is live at `https://myapp.<BASE_DOMAIN>`.
3. Edit `apps/myapp/compose.yml` (env vars, healthcheck, `mem_limit`) and
   `secrets/myapp.env`, then `bin/infra deploy myapp`.
4. Commit `apps/myapp/` and push.
5. In the app repo, add the `SSH_HOST` / `SSH_USER` / `SSH_KEY` secrets and a
   deploy job that calls the reusable workflow (see `.github/workflows/deploy.yml`).

Rules: compose service names must start with the app name (they share
networks with every other app), never publish host ports (Caddy is the only
entry point), and give every service a healthcheck (`deploy` waits for it and
rolls back if it fails).

## Remove an app

```bash
bin/infra down myapp             # stop it, keep everything
bin/infra remove myapp           # final backup → stop → drop volumes, DB, data/myapp, apps/myapp
git commit -am "remove myapp"
```

The final backup stays in `backups/removed-myapp-<timestamp>/`.

## Deploys from CI

App repos build arm64 images, push them to GHCR, and call the reusable
workflow with the **digests**:

```yaml
deploy:
  needs: [build]
  if: github.event_name != 'pull_request'
  permissions: { contents: read, actions: read }
  uses: emiliosku/oci-infra/.github/workflows/deploy.yml@main
  with:
    app: poke-battles
    images: >-
      poke-battles-api=${{ needs.api.outputs.digest }}
      poke-battles-web=${{ needs.web.outputs.digest }}
  secrets:   # only these three; never `secrets: inherit`
    SSH_HOST: ${{ secrets.SSH_HOST }}
    SSH_USER: ${{ secrets.SSH_USER }}
    SSH_KEY: ${{ secrets.SSH_KEY }}
```

The workflow pins the server's SSH host keys, times out after 30 minutes, and
skips a deploy when a newer run on the same branch has already deployed
successfully, so an older build that finishes late can't overwrite a newer one.

The `ci-deploy` key in `~/.ssh/authorized_keys` is restricted to the CLI:

```
command="/home/ubuntu/oci-infra/bin/infra ci-hook",restrict ssh-ed25519 AAAA... ci-deploy@oci-infra
```

so CI can only run `deploy <app> <service>=sha256:<digest>... [rev=<git sha>]` and
`status`. The workflow passes the commit as `rev=`; it is stored as a comment in
`state/<app>.lock` and shown by the hub.
Services not listed in a deploy keep their current pin. Deploys, rollbacks,
`new` and `remove` are serialized with a host-wide lock (CI and shell alike).
Each deploy takes a pre-deploy backup (last 5 per app in `backups/predeploy/`)
and rolls back automatically if the app does not become healthy.

Rollback restores **images only**. If a new version ran DB migrations before
failing, the old image runs against the migrated schema: keep migrations
backward-compatible (expand, then contract), or restore the pre-deploy dump
that the failed deploy prints.

## Build hub

`apps/hub` ([emiliosku/hub](https://github.com/emiliosku/hub)) runs at
`https://hub.<BASE_DOMAIN>`. It is behind a GitHub login: the `hub-auth`
oauth2-proxy container, asked by Caddy's `forward_auth`. It offers:
- **Downloads:** APKs, which install straight from a phone.
- **Reports:** each build's test and coverage reports.
- **Directory:** every app with its health, deployed commit and links. The
  directory is built from `app.conf`:
  - `TITLE` (display name);
  - `REPO` (owner/name; also the only repo allowed to publish for this app);
  - `BRANCH` (the "main" channel, default `main`);
  - `APK=yes` (show install rows);
  - `LINKS="Label=/path ..."`.

App repos publish through the reusable workflows. The channel is derived by
the hub from the run's GitHub OIDC token, so no secret is involved:

```yaml
hub:          # after the jobs that upload the artifacts
  needs: [android, test]
  if: github.event.action != 'closed'
  permissions: { contents: read, id-token: write, actions: read }
  uses: emiliosku/oci-infra/.github/workflows/hub-publish.yml@main
  with:
    apk-artifact: pokebinder-release-apk
    reports-artifacts: pokedex-test-report pokedex-coverage-html
    version-name: ${{ needs.android.outputs.version-name }}
hub-cleanup:  # the workflow must also trigger on pull_request: types: [closed]
  if: github.event_name == 'pull_request' && github.event.action == 'closed'
  permissions: { id-token: write }
  uses: emiliosku/oci-infra/.github/workflows/hub-pr-closed.yml@main
```

| Run | Channel | Kept until |
|---|---|---|
| push of a `vX.Y.Z` tag on the main branch | release (`data/hub/releases/`, backed up) | forever |
| push of a `vX.Y.Z-rcN` tag on a `release/*` branch | release candidate (`data/hub/builds/`) | the release of `vX.Y.Z` |
| push to `BRANCH` | main (`data/hub/builds/`, not backed up) | the app's next release; newest 20 kept |
| `pull_request` | PR n (`data/hub/builds/`) | the PR closes |

Setup is a GitHub OAuth App (callback `https://hub.<BASE_DOMAIN>/oauth2/callback`)
and `secrets/hub.env`, filled in from `apps/hub/secrets.env.example`.

## Backups

- `bin/infra cron` installs the nightly backup (03:00) and a weekly image prune
  (`infra prune [--dry-run]`), which keeps each app's current and previous pins
  so rollback works without the registry.
- Each run writes `backups/<UTC timestamp>/` with `<app>.sql.gz`,
  `<app>-data.tar.gz` (for `DATA_DIRS`; `CACHE_DIRS` are skipped), `globals.sql.gz`
  (roles) and checksums.
- Retention: 14 daily, 8 weekly and 6 monthly (`infra.conf`).
- If `secrets/backup-key.txt` exists (an [age](https://age-encryption.org)
  identity from `age-keygen -o secrets/backup-key.txt`), dumps are encrypted to
  its public key and the plaintext is removed; an encryption failure aborts the
  backup. Keep a copy of that file off the server: offsite copies are useless
  without it. `bin/infra offsite` syncs `backups/` with rclone.

## Security

- Only 22 and 443 are open in the OCI security list. Port 80 is closed, so
  Caddy gets certificates through TLS-ALPN on 443.
- Apps never publish ports; PostgreSQL is only on the `db` network.
- `secrets/`, `state/`, `backups/` and `data/` are never committed.

## History

- 2026-06: bare-metal systemd services migrated to one Docker Compose stack.
- 2026-12: split into per-app compose projects + `bin/infra`; subdomains on
  sslip.io; digest-pinned deploys with rollback; restricted CI key.

### One-time migration from the single `oci-infra` project (done 2026-12-08)

Kept for reference and for rebuilding from an old checkout. The old project
held ports 80/443 and the same volumes, so it had to be stopped first.

1. `bin/infra backup` won't work yet; take a `pg_dumpall` from the old postgres.
2. Secrets: `secrets/core.env` gets `POSTGRES_PASSWORD` from the old root
   `.env`; each `secrets/<app>.env` gets its `DB_PASSWORD` (poke-battles: the old
   `POKE_BATTLES_DB_PASSWORD`); `secrets/caddy.env` gets
   `VALKYRIE_BASIC_AUTH_HASH`. Then move the old `.env` out of the repo root.
3. Valkyrie data moves to `data/valkyrie/{import,annotations}`.
4. Stop the old stack, keeping volumes:
   `docker rm -f $(docker ps -aq --filter label=com.docker.compose.project=oci-infra)`.
   Before that, copy AhoyApp photos out of its container (it had no volume):
   `docker cp oci-infra-ahoyapp-1:/app/uploads/. data/ahoyapp/uploads/` and
   `sudo chown -R 100:101 data/ahoyapp/uploads` (the 2026-12-08 migration found
   none there; the 4 referenced photos came from the systemd-era
   `/var/lib/ahoyapp/uploads`).
5. `bin/infra up core`, then `bin/infra deploy <app>` per app (pin the digests
   that were running), `bin/infra status`, `bin/infra cron`.

## GHCR access (server)

The server pulls private images with a classic PAT that has **only**
`read:packages`, stored by `docker login ghcr.io -u emiliosku` in
`~/.docker/config.json`. When it expires, deploys fail with
`cannot pull … (registry login expired?)`; create a new token and log in again.
