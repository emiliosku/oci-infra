#!/usr/bin/env bash
# restore-drill.sh — Verify backup integrity by restoring into a temporary database
# Usage: ./scripts/restore-drill.sh [backup_timestamp]
# If no timestamp given, uses the most recent backup.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(dirname "$SCRIPT_DIR")"
BACKUP_DIR="${COMPOSE_DIR}/backups"

if [ -z "${1:-}" ]; then
    TIMESTAMP=$(ls -1 "${BACKUP_DIR}" | sort -r | head -1)
    echo "Using most recent backup: ${TIMESTAMP}"
else
    TIMESTAMP="$1"
fi

DRILL_DBS="pokebinder ahoyapp poke_battles"
SUFFIX="_drill_$(date +%s)"

echo "=== Restore drill started at $(date -u) ==="
echo "Backup: ${TIMESTAMP}"
echo ""

for DB in ${DRILL_DBS}; do
    DRILL_DB="${DB}${SUFFIX}"
    FILE="${BACKUP_DIR}/${TIMESTAMP}/${DB}.sql.gz"

    if [ -f "${FILE}.age" ]; then
        AGE_KEY="${COMPOSE_DIR}/secrets/backup-key.txt"
        if [ ! -f "${AGE_KEY}" ]; then
            echo "ERROR: Encrypted backup ${FILE}.age found but no age key at ${AGE_KEY}"
            exit 1
        fi
        echo "Decrypting ${DB}.sql.gz.age..."
        age -d -i "${AGE_KEY}" -o "${FILE}" "${FILE}.age"
    fi

    if [ ! -f "${FILE}" ]; then
        echo "ERROR: Backup file not found: ${FILE}"
        exit 1
    fi

    echo "Restoring ${DB} -> ${DRILL_DB}..."
    docker compose -f "${COMPOSE_DIR}/docker-compose.yml" exec -T postgres \
        psql -U postgres -c "CREATE DATABASE \"${DRILL_DB}\";" 2>/dev/null || true

    gunzip -c "${FILE}" | docker compose -f "${COMPOSE_DIR}/docker-compose.yml" exec -T postgres \
        psql -U postgres -d "${DRILL_DB}" 2>&1 | tail -5

    ROW_COUNT=$(docker compose -f "${COMPOSE_DIR}/docker-compose.yml" exec -T postgres \
        psql -U postgres -d "${DRILL_DB}" -t -c "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public';" 2>/dev/null | tr -d ' ')
    echo "  -> ${DRILL_DB}: ${ROW_COUNT} tables"

    echo "Dropping drill database ${DRILL_DB}..."
    docker compose -f "${COMPOSE_DIR}/docker-compose.yml" exec -T postgres \
        psql -U postgres -c "DROP DATABASE IF EXISTS \"${DRILL_DB}\";" 2>/dev/null

    # Re-encrypt if we decrypted
    if [ -f "${FILE}" ] && [ -f "${FILE}.age" ]; then
        rm "${FILE}"
    fi
    echo ""
done

echo "=== Restore drill completed successfully ==="