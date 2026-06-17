#!/usr/bin/env bash
# redeploy.sh — Pull and redeploy a single backend service from GHCR
# Usage: ./scripts/redeploy.sh <service-name> [options]
#
# Options:
#   --dry-run       Pull image but don't restart the service
#
# Examples:
#   ./scripts/redeploy.sh pokebinder
#   ./scripts/redeploy.sh ahoyapp
#   ./scripts/redeploy.sh poke-battles-api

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

SERVICE="${1:-}"
DRY_RUN=false

for arg in "$@"; do
    case "${arg}" in
        --dry-run) DRY_RUN=true ;;
    esac
done

if [ -z "${SERVICE}" ]; then
    echo "Usage: $0 <service-name> [--dry-run]"
    echo ""
    echo "Available services:"
    grep -E '^  [a-z]' "${COMPOSE_DIR}/docker-compose.yml" | sed 's/://g' | awk '{print "  " $1}'
    exit 1
fi

# Validate service name
if ! grep -q "^  ${SERVICE}:" "${COMPOSE_DIR}/docker-compose.yml"; then
    error "Service '${SERVICE}' not found in docker-compose.yml"
fi

cd "${COMPOSE_DIR}"

info "=== Redeploying: ${SERVICE} ==="

# Pre-deploy backup
info "Running pre-deploy backup..."
bash "${SCRIPT_DIR}/backup.sh" || warn "Backup failed, continuing anyway"

# Pull latest image from GHCR
info "Pulling latest image for ${SERVICE}..."
docker compose pull "${SERVICE}" || error "Failed to pull image"

if [ "${DRY_RUN}" = true ]; then
    info "Dry run — not restarting service"
    exit 0
fi

# Restart service
info "Restarting ${SERVICE}..."
docker compose up -d "${SERVICE}" || error "Failed to start ${SERVICE}"

# Health check
info "Waiting for ${SERVICE} to become healthy..."
retries=0
until docker compose ps "${SERVICE}" 2>/dev/null | grep -q "healthy"; do
    retries=$((retries + 1))
    if [ $retries -ge 20 ]; then
        error "${SERVICE} did not become healthy within 100 seconds"
    fi
    sleep 5
    info "  Waiting... ($((retries * 5))s)"
done

info "${SERVICE}: healthy"

info "=== Redeploy complete: ${SERVICE} ==="