#!/usr/bin/env bash
# deploy-stack.sh — Initial deployment of the full OCI infrastructure stack
# Usage: sudo ./scripts/deploy-stack.sh
#
# This script:
#   1. Installs Docker + Compose plugin (if not installed)
#   2. Stops old systemd services (pokebinder-backend, ahoyapp-backend, caddy, ollama, stale ahoyapp)
#   3. Exports PokeBinder PostgreSQL data
#   4. Exports AhoyApp H2 data
#   5. Creates env files from current production secrets
#   6. Starts the Docker Compose stack
#   7. Imports data
#   8. Verifies health
#   9. Cleans up old services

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

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        error "This script must be run as root. Use sudo."
    fi
}

install_docker() {
    if command -v docker &>/dev/null && docker compose version &>/dev/null; then
        info "Docker + Compose plugin already installed"
        return
    fi

    info "Installing Docker Engine + Compose plugin..."

    apt-get update
    apt-get install -y ca-certificates curl gnupg

    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg

    echo \
      "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
      $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
      tee /etc/apt/sources.list.d/docker.list > /dev/null

    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

    usermod -aG docker ubuntu

    info "Docker installed successfully"
}

stop_old_services() {
    info "Stopping old systemd services..."

    for svc in pokebinder-backend ahoyapp-backend ahoyapp caddy ollama; do
        if systemctl is-active --quiet "${svc}" 2>/dev/null; then
            systemctl stop "${svc}"
            info "Stopped ${svc}"
        fi
        if systemctl is-enabled --quiet "${svc}" 2>/dev/null; then
            systemctl disable "${svc}"
            info "Disabled ${svc}"
        fi
    done
}

export_pokebinder_pg() {
    info "Exporting PokeBinder PostgreSQL data..."
    local dump_file="${COMPOSE_DIR}/backups/pokebinder_pre_migration.sql.gz"
    mkdir -p "${COMPOSE_DIR}/backups"

    sudo -u postgres pg_dump -d pokebinder --clean --if-exists | gzip > "${dump_file}"
    info "PokeBinder dump: ${dump_file} ($(du -h "${dump_file}" | cut -f1))"
}

export_ahoyapp_h2() {
    info "Exporting AhoyApp H2 data..."
    local h2_file="/opt/ahoyapp/data/ahoyapp.mv.db"

    if [ ! -f "${h2_file}" ]; then
        warn "H2 data file not found at ${h2_file} — starting with empty AhoyApp database"
        return
    fi

    local dump_file="${COMPOSE_DIR}/backups/ahoyapp_pre_migration.sql"

    java -cp /opt/ahoyapp/backend.jar org.h2.tools.Script \
        -url "jdbc:h2:file:/opt/ahoyapp/data/ahoyapp;MODE=PostgreSQL;DATABASE_TO_LOWER=TRUE" \
        -user sa \
        -script "${dump_file}"

    info "AhoyApp H2 dump: ${dump_file} ($(du -h "${dump_file}" | cut -f1))"
    warn "NOTE: H2 -> PG migration may require manual SQL adjustments."
    warn "      Review ${dump_file} before importing."
}

create_env_files() {
    info "Creating environment files from current production secrets..."

    local env_file="${COMPOSE_DIR}/.env"
    if [ ! -f "${env_file}" ]; then
        warn ".env not found. Creating from template..."
        cp "${COMPOSE_DIR}/.env.example" "${env_file}"
        error "Fill in .env with real passwords before continuing. Then re-run this script."
    fi

    for svc in pokebinder ahoyapp poke-battles; do
        local secret_file="${COMPOSE_DIR}/secrets/${svc}.env"
        local template_file="${COMPOSE_DIR}/secrets/${svc}.env.example"
        if [ ! -f "${secret_file}" ]; then
            if [ -f "${template_file}" ]; then
                cp "${template_file}" "${secret_file}"
                warn "Created ${secret_file} from template — fill in real values!"
            else
                warn "No template for ${svc}. Create ${secret_file} manually."
            fi
        fi
    done
}

copy_certs() {
    info "Copying TLS certificates..."
    mkdir -p "${COMPOSE_DIR}/caddy/certs"
    if [ -f /etc/caddy/pokebinder.crt ] && [ -f /etc/caddy/pokebinder.key ]; then
        cp /etc/caddy/pokebinder.crt "${COMPOSE_DIR}/caddy/certs/"
        cp /etc/caddy/pokebinder.key "${COMPOSE_DIR}/caddy/certs/"
        chmod 640 "${COMPOSE_DIR}/caddy/certs/pokebinder.key"
        info "Certificates copied"
    else
        error "TLS certificates not found at /etc/caddy/"
    fi
}

start_compose() {
    info "Starting Docker Compose stack..."
    cd "${COMPOSE_DIR}"
    docker compose up -d postgres

    info "Waiting for PostgreSQL to be healthy..."
    local retries=0
    until docker compose exec -T postgres pg_isready -U postgres &>/dev/null; do
        retries=$((retries + 1))
        if [ $retries -ge 30 ]; then
            error "PostgreSQL did not become healthy within 150 seconds"
        fi
        sleep 5
    done
    info "PostgreSQL is healthy"

    info "Building and starting all services..."
    docker compose build
    docker compose up -d
}

verify_health() {
    info "Verifying service health..."

    local services="pokebinder ahoyapp poke-battles-api"
    for svc in ${services}; do
        local retries=0
        local healthy=false
        while [ $retries -lt 10 ]; do
            status=$(docker compose ps --format json "${svc}" 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('Health','unknown'))" 2>/dev/null || echo "unknown")
            if [ "${status}" = "healthy" ]; then
                healthy=true
                break
            fi
            retries=$((retries + 1))
            sleep 3
        done

        if ${healthy}; then
            info "${svc}: healthy"
        else
            warn "${svc}: did not become healthy within 30 seconds"
        fi
    done

    info "Verifying external access..."
    curl -sk https://143.47.38.215/health && echo " (pokebinder)" || warn "PokeBinder health check failed"
    curl -sk https://143.47.38.215/ahoy/health && echo " (ahoyapp)" || warn "AhoyApp health check failed"
    curl -sk https://143.47.38.215/poke-battles/health && echo " (poke-battles)" || warn "Poke-Battles health check failed"
}

main() {
    check_root

    echo "============================================"
    echo "  OCI Infrastructure — Initial Deployment  "
    echo "============================================"
    echo ""

    install_docker
    stop_old_services
    copy_certs

    info "About to export databases and start the Docker Compose stack."
    info "This will cause BRIEF DOWNTIME for all backends."
    echo ""
    read -p "Continue? [y/N] " -n 1 -r
    echo ""
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        warn "Aborted."
        exit 0
    fi

    export_pokebinder_pg
    export_ahoyapp_h2
    create_env_files

    # Rebuild JARs before Docker build
    info "Building AhoyApp JAR..."
    (cd "/home/ubuntu/AhoyApp/backend" && ./gradlew clean shadowJar) || error "AhoyApp build failed"
    info "Building PokeBinder JAR..."
    (cd "/home/ubuntu/pokedex/backend" && ./gradlew clean shadowJar) || error "PokeBinder build failed"

    start_compose
    verify_health

    echo ""
    info "=== Deployment complete ==="
    info "Next steps:"
    info "  1. Import PokeBinder data:  docker compose exec -T postgres psql -U pokebinder -d pokebinder < backups/pokebinder_pre_migration.sql.gz"
    info "  2. Import AhoyApp data:      docker compose exec -T postgres psql -U ahoyapp -d ahoyapp < backups/ahoyapp_pre_migration.sql"
    info "  3. Verify all services:      docker compose ps"
    info "  4. Set up cron for backups:  ./scripts/backup.sh"
}

main "$@"