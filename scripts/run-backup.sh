#!/usr/bin/env bash
set -Eeuo pipefail

log() {
  printf '%s %s\n' "$(date --iso-8601=seconds)" "$*"
}

die() {
  log "ERROR: $*"
  exit 1
}

: "${BACKUP_DATA_DIR:=/data}"

mkdir -p "${BACKUP_DATA_DIR}/metadata" "${BACKUP_DATA_DIR}/mirrors" "${BACKUP_DATA_DIR}/state"

exec 9>"${BACKUP_DATA_DIR}/state/backup.lock"
if ! flock -n 9; then
  die "Another backup run is already in progress"
fi

runner_python="${GH_BACKUP_RUNNER_PYTHON:-/opt/venv/bin/python3}"
exec "${runner_python}" -m gh_backup.runner
