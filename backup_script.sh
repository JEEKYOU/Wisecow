#!/usr/bin/env bash
set -uo pipefail


SOURCE_DIR="/path/to/local/directory"          
BACKUP_MODE="rsync"                            


REMOTE_USER="backupuser"
REMOTE_HOST="your-server.example.com"
REMOTE_PORT="22"
REMOTE_DIR="/path/to/remote/backups"
SSH_KEY="/home/$USER/.ssh/id_ed25519"


RCLONE_REMOTE="myremote:backups"


LOG_FILE="/var/log/dir_backup.log"             
NOTIFY_EMAIL=""                                


CRON_SCHEDULE="0 2 * * 5"

SCRIPT_PATH="$(readlink -f "$0")"
TIMESTAMP="$(date '+%Y-%m-%d_%H-%M-%S')"
START_TIME="$(date +%s)"
HOSTNAME_SHORT="$(hostname -s)"


mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || LOG_FILE="/tmp/dir_backup.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

schedule_cron() {
    local cron_job="${CRON_SCHEDULE} ${SCRIPT_PATH} >/dev/null 2>&1"
    local current_crontab
    current_crontab="$(crontab -l 2>/dev/null || true)"

    
    local updated_crontab
    updated_crontab="$(echo "$current_crontab" | grep -vF "$SCRIPT_PATH" || true)"

    printf "%s\n%s\n" "$updated_crontab" "$cron_job" | sed '/^[[:space:]]*$/d' | crontab -

    echo "Cron job installed successfully:"
    echo "  $cron_job"
    exit 0
}

send_report() {
    local status="$1"
    local details="$2"
    local end_time
    end_time="$(date +%s)"
    local duration=$((end_time - START_TIME))

    local report
    report=$(cat <<EOF
========================================
BACKUP REPORT - ${status}
========================================
Host:        ${HOSTNAME_SHORT}
Source:      ${SOURCE_DIR}
Mode:        ${BACKUP_MODE}
Timestamp:   ${TIMESTAMP}
Duration:    ${duration}s
Details:     ${details}
Log File:    ${LOG_FILE}
========================================
EOF
)

    echo "$report" | tee -a "$LOG_FILE"

    if [[ -n "$NOTIFY_EMAIL" ]] && command -v mail >/dev/null 2>&1; then
        echo "$report" | mail -s "[Backup ${status}] ${HOSTNAME_SHORT} - ${SOURCE_DIR}" "$NOTIFY_EMAIL"
    fi
}

# Handle optional --install-cron flag
if [[ "${1:-}" == "--install-cron" ]]; then
    schedule_cron
fi

# Validate source directory
if [[ ! -d "$SOURCE_DIR" ]]; then
    send_report "FAILURE" "Source directory does not exist: ${SOURCE_DIR}"
    exit 1
fi

log "Starting ${BACKUP_MODE} backup of '${SOURCE_DIR}'..."

# Run backup based on selected mode
EXIT_CODE=0
case "$BACKUP_MODE" in
    rsync)
        rsync -avz --delete \
            -e "ssh -i ${SSH_KEY} -p ${REMOTE_PORT} -o BatchMode=yes -o StrictHostKeyChecking=accept-new" \
            "${SOURCE_DIR}/" "${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_DIR}/latest/" \
            >>"$LOG_FILE" 2>&1
        EXIT_CODE=$?
        ;;
    s3)
        aws s3 sync "${SOURCE_DIR}" "${S3_BUCKET}" --delete \
            >>"$LOG_FILE" 2>&1
        EXIT_CODE=$?
        ;;
    rclone)
        rclone sync "${SOURCE_DIR}" "${RCLONE_REMOTE}" \
            >>"$LOG_FILE" 2>&1
        EXIT_CODE=$?
        ;;
    *)
        send_report "FAILURE" "Invalid BACKUP_MODE: '${BACKUP_MODE}'. Use rsync, s3, or rclone."
        exit 1
        ;;
esac

# Generate final report
if [[ $EXIT_CODE -eq 0 ]]; then
    send_report "SUCCESS" "Backup completed without errors."
    exit 0
else
    send_report "FAILURE" "Backup command exited with code ${EXIT_CODE}. Check log for details."
    exit "$EXIT_CODE"
fi