#!/bin/sh
# dnsmasq Watchdog - Monitors and recovers dnsmasq daemon
# Already well-optimized

PATH=/bin:/usr/bin:/sbin:/usr/sbin
LOG="/jffs/logs/r7000_dnsmasq_watchdog.log"

mkdir -p /jffs/logs

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') r7000_dnsmasq_watchdog: $*" >> "$LOG"
    logger -t r7000_dnsmasq_watchdog "$*"
}

if pidof dnsmasq >/dev/null 2>&1; then
    log "dnsmasq running; no action"
    exit 0
fi

log "dnsmasq not running; starting dnsmasq"
startservice dnsmasq
sleep 3

if pidof dnsmasq >/dev/null 2>&1; then
    log "dnsmasq recovered"
    exit 0
fi

log "dnsmasq still not running after startservice"
exit 1