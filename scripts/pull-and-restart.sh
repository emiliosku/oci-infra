#!/usr/bin/env bash
# pull-and-restart.sh — Pull latest images from GHCR and restart stack
# Usage: sudo ./scripts/pull-and-restart.sh
#
# Designed for CI-triggered or manual updates on the production host.
# Builds happen in CI; this server only pulls pre-built images.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(dirname "$SCRIPT_DIR")"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

cd "${COMPOSE_DIR}"

echo "============================================"
echo "  OCI Infrastructure — Pull & Restart"
echo "============================================"
echo ""

# Pre-update backup
info "Running pre-update backup..."
bash "${SCRIPT_DIR}/backup.sh" || warn "Backup failed, continuing anyway"

# Pull all images
info "Pulling latest images..."
docker compose pull || error "Failed to pull images"

# Restart all services
info "Restarting all services..."
docker compose up -d || error "Failed to restart services"

# Reload Caddy config (picks up any Caddyfile changes)
info "Reloading Caddy configuration..."
docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile 2>/dev/null || \
    warn "Caddy reload skipped (first start or container not ready)"

# Health check
info "Waiting for services to become healthy..."
sleep 10

for svc in caddy postgres pokebinder ahoyapp poke-battles-api poke-battles-web poke-battles-showdown-client poke-battles-showdown; do
    retries=0
    healthy=false
    while [ $retries -lt 12 ]; do
        if docker compose ps --format json "${svc}" 2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); exit(0 if d.get('Health')=='healthy' else 1)" 2>/dev/null; then
            healthy=true
            break
        fi
        retries=$((retries + 1))
        sleep 5
    done
    if ${healthy}; then
        info "${svc}: healthy"
    else
        warn "${svc}: did not become healthy within 60 seconds"
    fi
done

echo ""
info "=== Pull & restart complete ==="
info "Verify: docker compose ps"
