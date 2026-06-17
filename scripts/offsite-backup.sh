#!/usr/bin/env bash
# offsite-backup.sh — Sync backups to offsite storage
# Usage: ./scripts/offsite-backup.sh
# Requires: rclone configured with a remote named "offsite"

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(dirname "$SCRIPT_DIR")"
BACKUP_DIR="${COMPOSE_DIR}/backups"

REMOTE="${OFFSITE_REMOTE:-offsite}"
REMOTE_PATH="${OFFSITE_PATH:-oci-infra/backups}"

echo "=== Offsite backup sync started at $(date -u) ==="

if ! command -v rclone &>/dev/null; then
    echo "ERROR: rclone not installed. Install with: https://rclone.org/install/"
    exit 1
fi

rclone sync "${BACKUP_DIR}" "${REMOTE}:${REMOTE_PATH}" \
    --progress \
    --transfers 4 \
    --checkers 8 \
    --contimeout 60s \
    --timeout 300s \
    --retries 3

echo "=== Offsite backup sync completed ==="