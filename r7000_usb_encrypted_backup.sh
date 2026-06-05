#!/bin/sh
# USB Encrypted Backup - Creates GPG-encrypted router backups
# OPTIMIZED: consolidated checks, single safe_path function

PATH=/opt/bin:/opt/sbin:/bin:/usr/bin:/sbin:/usr/sbin
GNUPGHOME="/jffs/.gnupg"
USB_BASE="/tmp/mnt/sda1"
ARCHIVE_BASE="$USB_BASE/router-archive"
BACKUP_DIR="$ARCHIVE_BASE/r7000/backups"
LOG_DIR="$ARCHIVE_BASE/r7000/logs"
LOG_FILE="$LOG_DIR/r7000_usb_encrypted_backup.log"
RECIPIENT="593DECA7"

export PATH GNUPGHOME

log_msg() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG_FILE"
}

fail_exit() {
    log_msg "ERROR: $*"
    echo "ERROR: $*"
    exit 1
}

STAMP="$(date +%Y%m%d-%H%M%S)"
HOST="$(nvram get router_name 2>/dev/null)" || HOST="$(hostname 2>/dev/null)" || HOST="r7000"
WORK_DIR="/tmp/r7000-backup-$STAMP"
PLAIN_TAR="/tmp/${HOST}-backup-${STAMP}.tar.gz"
ENC_FILE="$BACKUP_DIR/${HOST}-backup-${STAMP}.tar.gz.gpg"

mkdir -p "$LOG_DIR" "$BACKUP_DIR" || exit 1

log_msg "Starting R7000 encrypted backup: $STAMP"

[ -d "$USB_BASE" ] || fail_exit "USB base missing: $USB_BASE"
[ -d "$BACKUP_DIR" ] || fail_exit "Backup dir missing: $BACKUP_DIR"
[ -d "$LOG_DIR" ] || fail_exit "Log dir missing: $LOG_DIR"
[ -d "$GNUPGHOME" ] || fail_exit "GNUPGHOME missing: $GNUPGHOME"

mount | grep -q ' /tmp/mnt/sda1 ' || fail_exit "/tmp/mnt/sda1 is not mounted"
command -v gpg >/dev/null 2>&1 || fail_exit "gpg not found in PATH"
gpg --list-keys "$RECIPIENT" >/dev/null 2>&1 || fail_exit "recipient key not found: $RECIPIENT"

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/files" "$WORK_DIR/scripts" || fail_exit "could not create work dir"

{
    echo "Backup timestamp: $STAMP"
    echo "Hostname: $(hostname 2>/dev/null)"
    echo "Router name: $(nvram get router_name 2>/dev/null)"
    echo
    echo "DD-WRT version/loginprompt:"
    cat /tmp/loginprompt 2>/dev/null
    echo
    echo "Kernel:"
    uname -a
    echo
    echo "Mounts:"
    mount
    echo
    echo "Disk usage:"
    df -h
    echo
    echo "Interfaces:"
    ifconfig -a
    echo
    echo "Bridge state:"
    brctl show 2>/dev/null
    echo
    echo "Routes:"
    route -n
    echo
    echo "Processes of interest:"
    ps | grep -E 'dnsmasq|wpa|nas|cron|gpg|opkg' | grep -v grep
} > "$WORK_DIR/system-summary.txt" 2>&1

nvram show > "$WORK_DIR/nvram-show.txt" 2>&1

safe_path() {
    echo "$1" | sed 's#^/##; s#/#_#g'
}

for f in /tmp/loginprompt /tmp/dnsmasq.conf /tmp/resolv.dnsmasq /tmp/resolv.conf /tmp/udhcpd.conf /tmp/wanup /jffs/pubkey.asc; do
    [ -f "$f" ] && cp -p "$f" "$WORK_DIR/files/$(safe_path "$f")" 2>/dev/null
done

for d in /jffs/scripts /jffs/configs; do
    if [ -d "$d" ]; then
        SAFE_NAME="$(safe_path "$d")"
        mkdir -p "$WORK_DIR/scripts/$SAFE_NAME"
        cp -a "$d"/* "$WORK_DIR/scripts/$SAFE_NAME/" 2>/dev/null || true
    fi
done

tar -czf "$PLAIN_TAR" -C "$WORK_DIR" . || {
    rm -rf "$WORK_DIR" "$PLAIN_TAR"
    fail_exit "tar creation failed"
}

gpg --batch --yes --trust-model always --encrypt -r "$RECIPIENT" -o "$ENC_FILE" "$PLAIN_TAR" || {
    rm -rf "$WORK_DIR" "$PLAIN_TAR"
    fail_exit "GPG encryption failed"
}

rm -rf "$WORK_DIR" "$PLAIN_TAR"

if [ -f "$ENC_FILE" ]; then
    SIZE="$(ls -lh "$ENC_FILE" | awk '{print $5}')"
    log_msg "OK backup created: $ENC_FILE size=$SIZE"
    echo "OK backup created: $ENC_FILE"
    exit 0
else
    fail_exit "encrypted file missing after backup"
fi