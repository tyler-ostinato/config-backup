#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
ENV_FILE="${SCRIPT_DIR}/.env"
KEY_FILE="${SCRIPT_DIR}/gcs-key.json"

if [ ! -f "${ENV_FILE}" ]; then
    echo "✗ .env not found at ${ENV_FILE}" >&2; exit 1
fi
if [ ! -f "${KEY_FILE}" ]; then
    echo "✗ gcs-key.json not found at ${KEY_FILE}" >&2; exit 1
fi

# shellcheck disable=SC1090
set -a
source "${ENV_FILE}"
set +a

if [ -z "${BACKUP_BUCKET:-}" ]; then
    echo "✗ BACKUP_BUCKET is not set in .env" >&2; exit 1
fi

# rclone env vars are already exported via .env — just set the key file path
export RCLONE_CONFIG_REMOTE_SERVICE_ACCOUNT_FILE="${KEY_FILE}"

# ---------------------------------------------------------------------------
# App definitions: "gcs_prefix:local_path"
# ---------------------------------------------------------------------------
declare -A APPS=(
    [radarr]="radarr:/home/tostinat/development/radarr/configs"
    [sonarr]="sonarr:/home/tostinat/development/sonarr/configs"
    [prowlarr]="prowlarr:/home/tostinat/development/prowlarr/configs"
    [qbittorrent]="qbittorrent:/home/tostinat/development/qbittorrent/configs"
    [home-assistant/config]="home-assistant/config:/home/tostinat/development/home-assistant/config"
    [home-assistant/data]="home-assistant/data:/home/tostinat/development/home-assistant/data"
    [jellyfin]="jellyfin:/home/tostinat/development/jellyfin/configs"
)

APP_ORDER=(radarr sonarr prowlarr qbittorrent "home-assistant/config" "home-assistant/data" jellyfin)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
restore_app() {
    local app="$1"
    if [ -z "${APPS[$app]+_}" ]; then
        echo "✗ Unknown app: '${app}'. Valid options: ${APP_ORDER[*]}" >&2; exit 1
    fi

    local gcs_prefix local_path
    gcs_prefix="${APPS[$app]%%:*}"
    local_path="${APPS[$app]#*:}"

    echo ""
    echo "==> Restoring ${app} from remote:${BACKUP_BUCKET}/${gcs_prefix} → ${local_path}"
    rclone copy "remote:${BACKUP_BUCKET}/${gcs_prefix}" "${local_path}" -v
    echo "==> Done: ${app}"
}

restore_all() {
    echo "==> Restoring all apps from GCS bucket: ${BACKUP_BUCKET}"
    for app in "${APP_ORDER[@]}"; do
        restore_app "${app}"
    done
    echo ""
    echo "==> All restores complete."
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
if ! command -v rclone &>/dev/null; then
    echo "✗ rclone is not installed. Run: sudo apt install rclone" >&2; exit 1
fi

case "${1:-}" in
    all)
        restore_all
        ;;
    "")
        echo "Restore configs from GCS bucket: ${BACKUP_BUCKET}"
        echo ""
        echo "Apps available:"
        for app in "${APP_ORDER[@]}"; do
            echo "  ${app}"
        done
        echo ""
        read -rp "Enter app name to restore (or 'all'): " choice
        if [ "${choice}" = "all" ]; then
            restore_all
        else
            restore_app "${choice}"
        fi
        ;;
    *)
        restore_app "${1}"
        ;;
esac
