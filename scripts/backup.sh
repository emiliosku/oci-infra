#!/usr/bin/env bash
# backup.sh — Dump all PostgreSQL databases from the compose stack
# Usage: ./scripts/backup.sh
# Outputs: /opt/compose/backups/<timestamp>/*.sql.gz.age

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(dirname "$SCRIPT_DIR")"
BACKUP_DIR="${COMPOSE_DIR}/backups"
TIMESTAMP=$(date -u +"%Y%m%d_%H%M%S")

mkdir -p "${BACKUP_DIR}/${TIMESTAMP}"

echo "=== Backup started at $(date -u) ==="

for DB in pokebinder ahoyapp poke_battles; do
    echo "Backing up database: ${DB}"
    docker compose -f "${COMPOSE_DIR}/docker-compose.yml" exec -T postgres \
        pg_dump -U "postgres" -d "${DB}" \
    | gzip > "${BACKUP_DIR}/${TIMESTAMP}/${DB}.sql.gz"
    echo "  -> ${BACKUP_DIR}/${TIMESTAMP}/${DB}.sql.gz ($(du -h "${BACKUP_DIR}/${TIMESTAMP}/${DB}.sql.gz" | cut -f1))"
done

# Persist Valkyrie annotation decisions separately from PostgreSQL.
tar -C "${COMPOSE_DIR}/data" -czf \
    "${BACKUP_DIR}/${TIMESTAMP}/mom-ai-author-data.tar.gz" \
    mom-ai-author

# Age encryption (if age key exists)
AGE_KEY="${COMPOSE_DIR}/secrets/backup-key.txt"
if [ -f "${AGE_KEY}" ]; then
    echo "Encrypting backups with age..."
    for f in "${BACKUP_DIR}/${TIMESTAMP}"/*.sql.gz; do
        age -r "$(cat "${AGE_KEY}" | head -1)" -o "${f}.age" "${f}" && rm "${f}"
        echo "  -> ${f}.age"
    done
fi

# SHA256 checksums
echo "Generating checksums..."
(cd "${BACKUP_DIR}/${TIMESTAMP}" && sha256sum * > checksums.sha256)

echo "=== Backup completed: ${TIMESTAMP} ==="
ls -la "${BACKUP_DIR}/${TIMESTAMP}/"
