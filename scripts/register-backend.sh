#!/usr/bin/env bash
# register-backend.sh — Add a new backend to the Docker Compose stack
# Usage: ./scripts/register-backend.sh --name myapi --port 9000 --route /myapi --pg-db myapi [--repo-dir ~/myapi]
#
# This script:
#   1. Validates the name/port/route don't conflict with existing services
#   2. Appends a service block to docker-compose.yml
#   3. Adds a Caddy route to caddy/Caddyfile
#   4. Creates a PG user + database (if --pg-db is set)
#   5. Creates a secrets/<name>.env template
#   6. Prints next steps

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(dirname "$SCRIPT_DIR")"

NAME=""
PORT=""
ROUTE=""
PG_DB=""
REPO_DIR=""

show_usage() {
    echo "Usage: $0 --name NAME --port PORT --route ROUTE [--pg-db DB] [--repo-dir DIR]"
    echo ""
    echo "  --name       Service name (lowercase, no spaces, used as docker compose service name)"
    echo "  --port       Internal port the service listens on"
    echo "  --route      Caddy route prefix (e.g. /myapi)"
    echo "  --pg-db      Optional: create a PostgreSQL database with this name"
    echo "  --repo-dir   Optional: local repo directory for build context"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --name)    NAME="$2"; shift 2 ;;
        --port)    PORT="$2"; shift 2 ;;
        --route)   ROUTE="$2"; shift 2 ;;
        --pg-db)   PG_DB="$2"; shift 2 ;;
        --repo-dir) REPO_DIR="$2"; shift 2 ;;
        -h|--help) show_usage ;;
        *) echo "Unknown option: $1"; show_usage ;;
    esac
done

if [ -z "${NAME}" ] || [ -z "${PORT}" ] || [ -z "${ROUTE}" ]; then
    echo "ERROR: --name, --port, and --route are required."
    show_usage
fi

COMPOSE_FILE="${COMPOSE_DIR}/docker-compose.yml"
CADDYFILE="${COMPOSE_DIR}/caddy/Caddyfile"

# Validate name format
if ! [[ "${NAME}" =~ ^[a-z][a-z0-9-]*$ ]]; then
    echo "ERROR: Name must be lowercase, start with a letter, and contain only letters, numbers, and hyphens."
    exit 1
fi

# Check for conflicts in docker-compose.yml
if grep -q "  ${NAME}:" "${COMPOSE_FILE}" 2>/dev/null; then
    echo "ERROR: Service '${NAME}' already exists in docker-compose.yml"
    exit 1
fi

# Check port conflict
if grep -q ":${PORT}" "${COMPOSE_FILE}" 2>/dev/null; then
    echo "ERROR: Port ${PORT} is already used in docker-compose.yml"
    exit 1
fi

# Check Caddy route conflict
if grep -q "handle ${ROUTE}" "${CADDYFILE}" 2>/dev/null; then
    echo "ERROR: Route '${ROUTE}' already exists in Caddyfile"
    exit 1
fi

echo "=== Registering backend: ${NAME} ==="
echo "  Port:  ${PORT}"
echo "  Route: ${ROUTE}"
echo "  PG DB: ${PG_DB:-none}"
echo ""

# Generate password for PG user
if [ -n "${PG_DB}" ]; then
    DB_PASSWORD=$(openssl rand -base64 32 | tr -d '/+=' | head -c 32)
    echo "Generated DB password for '${NAME}' user: ${DB_PASSWORD}"
    echo "Add this to .env as $(echo "${NAME}" | tr 'a-z-' 'A-Z_')_DB_PASSWORD"
fi

# Create secrets template
ENV_TEMPLATE="${COMPOSE_DIR}/secrets/${NAME}.env.example"
cat > "${ENV_TEMPLATE}" <<EOF
# ${NAME} backend environment
# Copy to secrets/${NAME}.env and fill in real values
$(if [ -n "${PG_DB}" ]; then
echo "DATABASE_URL=jdbc:postgresql://postgres:5432/${PG_DB}"
echo "DATABASE_USER=${NAME//-/_}"
echo "DATABASE_PASSWORD=changeme_$(echo "${NAME}" | tr 'a-z-' 'a-z_')_db_password"
fi)
EOF
echo "Created: ${ENV_TEMPLATE}"

echo ""
echo "=== Manual steps required ==="
echo ""
echo "1. Add a service block to docker-compose.yml for '${NAME}'"
echo "   (see existing services for the pattern)"
echo ""
echo "2. Add a Caddy route to caddy/Caddyfile:"
echo ""
echo "    handle ${ROUTE}/* {"
echo "        uri strip_prefix ${ROUTE}"
echo "        reverse_proxy ${NAME}:${PORT}"
echo "    }"
echo ""
if [ -n "${PG_DB}" ]; then
echo "3. Create the PG database (after starting postgres):"
echo ""
echo "    docker compose exec postgres psql -U postgres -c \"CREATE USER ${NAME//-/_} WITH PASSWORD '\${$(echo "${NAME}" | tr 'a-z-' 'A-Z_')_DB_PASSWORD}';\""
echo "    docker compose exec postgres psql -U postgres -c \"CREATE DATABASE ${PG_DB} OWNER ${NAME//-/_};\""
echo ""
echo "4. Add '$(echo "${NAME}" | tr 'a-z-' 'A-Z_')_DB_PASSWORD=${DB_PASSWORD}' to .env"
echo ""
echo "5. Fill in secrets/${NAME}.env with real values"
fi
echo ""
echo "6. Build and start:"
echo ""
echo "    docker compose build ${NAME}"
echo "    docker compose up -d ${NAME}"
echo ""
echo "7. Reload Caddy:"
echo ""
echo "    docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile"
echo ""
echo "=== Done ==="