#!/usr/bin/env bash
# redeploy.sh — Rebuild and redeploy a single backend service
# Usage: ./scripts/redeploy.sh <service-name> [options]
#
# Options:
#   --no-tests      Skip running tests before building
#   --dry-run       Build image but don't restart the service
#
# Examples:
#   ./scripts/redeploy.sh pokebinder
#   ./scripts/redeploy.sh ahoyapp --no-tests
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
NO_TESTS=false
DRY_RUN=false

for arg in "$@"; do
    case "${arg}" in
        --no-tests) NO_TESTS=true ;;
        --dry-run) DRY_RUN=true ;;
    esac
done

if [ -z "${SERVICE}" ]; then
    echo "Usage: $0 <service-name> [--no-tests] [--dry-run]"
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

# Build steps depend on the service
case "${SERVICE}" in
    pokebinder)
        REPO_DIR="/home/ubuntu/pokedex"
        if [ "${NO_TESTS}" = false ]; then
            info "Running PokeBinder tests..."
            (cd "${REPO_DIR}" && ./gradlew :backend:test) || error "Tests failed"
        fi
        info "Building PokeBinder JAR..."
        (cd "${REPO_DIR}" && ./gradlew :backend:shadowJar) || error "Build failed"
        ;;
    ahoyapp)
        REPO_DIR="/home/ubuntu/AhoyApp/backend"
        if [ "${NO_TESTS}" = false ]; then
            info "Running AhoyApp tests..."
            (cd "${REPO_DIR}" && ./gradlew test) || error "Tests failed"
        fi
        info "Building AhoyApp JAR..."
        (cd "${REPO_DIR}" && ./gradlew shadowJar) || error "Build failed"
        ;;
    poke-battles-api|poke-battles-showdown)
        info "Docker build will handle source compilation..."
        ;;
    *)
        warn "Unknown service type for pre-build: ${SERVICE}"
        ;;
esac

# Build Docker image
info "Building Docker image for ${SERVICE}..."
docker compose build "${SERVICE}" || error "Docker build failed"

if [ "${DRY_RUN}" = true ]; then
    info "Dry run — not restarting service"
    exit 0
fi

# Restart service
info "Restarting ${SERVICE}..."
docker compose up -d "${SERVICE}" || error "Failed to start ${SERVICE}"

# Health check
info "Waiting for ${SERVICE} to become healthy..."
HEALTH_URL=""
case "${SERVICE}" in
    pokebinder)       HEALTH_URL="http://localhost:8081/health" ;;  # won't work inside Docker, need container check
    ahoyapp)          HEALTH_URL="http://localhost:8080/health" ;;
    poke-battles-api) HEALTH_URL="http://localhost:8000/health" ;;
esac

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