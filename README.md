# OCI Infrastructure

Docker Compose stack for hosting multiple backends on a single Oracle Cloud ARM instance.

## Architecture

```
Internet (:443)
      |
      v
+-- Caddy (reverse proxy, TLS) -----------------------------------+
|  /api/*             -> pokebinder:8081   (strip /api)           |
|  /health            -> pokebinder:8081                            |
|  /ahoy/*            -> ahoyapp:8080      (strip /ahoy)          |
|  /poke-battles/api/* -> poke-battles-api:8000 (strip prefix)   |
|  /poke-battles/ws/*  -> poke-battles-api:8000 (WebSocket)     |
+-----------------------------------------------------------------+
      |           |              |
      v           v              v
+----------+ +----------+ +--------------------+
| pokebinder| | ahoyapp  | | poke-battles-api  |
| Ktor      | | Ktor     | | FastAPI/uvicorn   |
| :8081     | | :8080    | | :8000             |
+-----+-----+ +----+-----+ +--------+----------+
      |              |                |
      v              v                v
+-----------------------------------------+
|        PostgreSQL 16 (container)        |
|  databases: pokebinder, ahoyapp,       |
|             poke_battles               |
+-----------------------------------------+
                          +------------------+
                          | showdown-server  |
                          | Node.js :8000    |
                          | (internal only)  |
                          +------------------+
```

## Services

| Service | Stack | Port | Database |
|---------|-------|------|---------|
| `caddy` | Caddy 2 | 443, 80 | N/A |
| `postgres` | PostgreSQL 16 | 5432 (internal) | 3 databases |
| `pokebinder` | Ktor (JVM) | 8081 (internal) | `pokebinder` PG |
| `ahoyapp` | Ktor (JVM) | 8080 (internal) | `ahoyapp` PG |
| `poke-battles-api` | FastAPI (Python) | 8000 (internal) | `poke_battles` PG |
| `poke-battles-showdown` | Node.js | 8000 (internal) | N/A |

Only Caddy ports 443 and 80 are externally accessible. All backend ports are isolated on Docker networks.

## Quick Start

1. **Prerequisites**: Docker + Compose plugin installed, env files configured

2. **Configure secrets**:
   ```bash
   cp .env.example .env                # edit with real passwords
   cp secrets/pokebinder.env.example secrets/pokebinder.env
   cp secrets/ahoyapp.env.example secrets/ahoyapp.env
   cp secrets/poke-battles.env.example secrets/poke-battles.env
   # Fill in all secrets/ .env files with real values
   ```

3. **Copy TLS certificates**:
   ```bash
   mkdir -p caddy/certs
   cp /etc/caddy/pokebinder.crt caddy/certs/
   cp /etc/caddy/pokebinder.key caddy/certs/
   chmod 640 caddy/certs/pokebinder.key
   ```

4. **Build and start**:
   ```bash
   docker compose build
   docker compose up -d
   ```

5. **Verify**:
   ```bash
   docker compose ps
   curl -sk https://143.47.38.215/health
   curl -sk https://143.47.38.215/ahoy/health
   curl -sk https://143.47.38.215/poke-battles/health
   ```

## Adding a New Backend

Use the registration script:

```bash
./scripts/register-backend.sh --name myapi --port 9000 --route /myapi --pg-db myapi
```

Then follow the printed instructions to add the service block to `docker-compose.yml`, add a Caddy route, create the PG database, and fill in secrets.

## Redeploying a Backend

```bash
# Rebuild and restart a single service
./scripts/redeploy.sh pokebinder
./scripts/redeploy.sh ahoyapp --no-tests
./scripts/redeploy.sh poke-battles-api
```

## Backups

```bash
# Backup all databases
./scripts/backup.sh

# Verify backup integrity (restore drill)
./scripts/restore-drill.sh

# Sync backups to offsite storage (requires rclone)
./scripts/offsite-backup.sh
```

## Directory Structure

```
oci-infra/
+-- docker-compose.yml      # Main compose file
+-- .env                     # PostgreSQL passwords (gitignored)
+-- caddy/
|   +-- Caddyfile            # Reverse proxy routes
|   +-- certs/               # TLS cert + key (gitignored)
+-- postgres/
|   +-- init-dbs.sh          # Creates PG users + databases on first init
+-- scripts/
|   +-- backup.sh             # Database backup (pg_dump + gzip + age)
|   +-- restore-drill.sh     # Verify backup by restoring to temp DB
|   +-- offsite-backup.sh    # rclone sync to offsite storage
|   +-- deploy-stack.sh      # Initial deployment (installs Docker, migrates data)
|   +-- redeploy.sh          # Rebuild + redeploy a single backend
|   +-- register-backend.sh  # Add a new backend to the stack
+-- secrets/                  # Per-backend .env files (gitignored)
|   +-- pokebinder.env
|   +-- ahoyapp.env
|   +-- poke-battles.env
+-- backups/                  # Database dumps (gitignored)
```

## Networks

- **proxy**: Caddy ↔ backend containers (for routing external traffic)
- **backend**: Backend containers ↔ PostgreSQL (for database access)

Backend containers are on both networks. PostgreSQL is only on the `backend` network (not accessible from Caddy or externally).

## Migration from Bare-Metal

See `scripts/deploy-stack.sh` for the automated migration script that:
1. Installs Docker + Compose
2. Stops old systemd services
3. Exports PokeBinder PostgreSQL data
4. Exports AhoyApp H2 data
5. Creates env files from production secrets
6. Starts the Docker Compose stack
7. Verifies service health

## Firewall

Only these ports should be open externally:
- **22** — SSH
- **443** — HTTPS (Caddy)
- **80** — HTTP (redirects to HTTPS via Caddy)

Backend ports (8080, 8081, 8000) are internal to Docker networks only.