#!/bin/sh
# WAN Watchdog - Monitors WAN connectivity and performs recovery
# OPTIMIZED: cache values, reduce subshells, consolidate awk operations

PATH=/bin:/usr/bin:/sbin:/usr/sbin
LOG="/jffs/logs/r7000_wan_watchdog.log"
STATE="/tmp/r7000_wan_watchdog.failcount"
LOCK="/tmp/r7000_wan_watchdog.lock"

UPLINK_IF="eth2"
TARGET_SSID="xfinitywifi"
FAIL_THRESHOLD=3
MIN_RSSI="-80"

mkdir -p /jffs/logs

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') r7000_wan_watchdog: $*" >> "$LOG"
    logger -t r7000_wan_watchdog "$*"
}

locked() {
    if [ -f "$LOCK" ]; then
        oldpid="$(cat "$LOCK" 2>/dev/null)" || return 0
        kill -0 "$oldpid" 2>/dev/null && {
            log "already running, exiting"
            exit 0
        }
    fi
    echo $$ > "$LOCK"
}

cleanup() {
    rm -f "$LOCK"
}
trap cleanup EXIT INT TERM

get_ip() {
    ifconfig "$UPLINK_IF" 2>/dev/null | awk '/inet addr:/ {
        sub("addr:", "", $2)
        print $2
        exit
    }'
}

get_gw() {
    route -n 2>/dev/null | awk -v ifc="$UPLINK_IF" '
        $1=="0.0.0.0" && $8==ifc {
            print $2
            exit
        }'
}

gateway_ok() {
    local gw
    gw="$(get_gw)" || return 1
    ping -c 1 -W 2 "$gw" >/dev/null 2>&1
}

internet_ok() {
    ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || \
        ping -c 1 -W 3 9.9.9.9 >/dev/null 2>&1
}

wan_looks_healthy() {
    local ipaddr gw
    
    ipaddr="$(get_ip)" || return 1
    gw="$(get_gw)" || return 1
    
    WAN_IP="$ipaddr"
    WAN_GW="$gw"
    
    gateway_ok
}

inc_fail() {
    local n
    n="$(cat "$STATE" 2>/dev/null)"
    case "$n" in
        ''|*[!0-9]*) n=0 ;;
    esac
    n=$((n + 1))
    echo "$n" > "$STATE"
    echo "$n"
}

clear_fail() {
    echo 0 > "$STATE"
}

safe_wan_restart() {
    log "hard failure threshold reached; restarting WAN service once"
    stopservice wan
    sleep 5
    startservice wan
    sleep 15
}

second_chance_force_join() {
    local best_bssid best_rssi
    
    command -v wl >/dev/null 2>&1 || {
        log "wl not found; skipping force join"
        return 1
    }

    log "attempting second-chance scan for $TARGET_SSID on $UPLINK_IF"

    wl -i "$UPLINK_IF" scan >/dev/null 2>&1
    sleep 5

    best_bssid=""
    best_rssi="-999"

    wl -i "$UPLINK_IF" scanresults 2>/dev/null | awk -v ssid="$TARGET_SSID" -v min_rssi="$MIN_RSSI" '
        /^SSID:/ {
            current_ssid=$0
            sub(/^SSID:[ ]*/, "", current_ssid)
        }
        /^BSSID:/ {
            current_bssid=$2
        }
        /RSSI:/ {
            for (i=1; i<=NF; i++) {
                if ($i=="RSSI:") {
                    current_rssi=$(i+1)
                    break
                }
            }
            if (current_ssid == ssid && current_rssi >= min_rssi) {
                print current_rssi, current_bssid
            }
        }
    ' | sort -rn | head -1 > /tmp/r7000_best_xfinitywifi

    if [ ! -s /tmp/r7000_best_xfinitywifi ]; then
        log "no suitable $TARGET_SSID BSSID found"
        return 1
    fi

    read -r best_rssi best_bssid < /tmp/r7000_best_xfinitywifi

    log "joining $TARGET_SSID bssid=$best_bssid rssi=$best_rssi"
    wl -i "$UPLINK_IF" join "$TARGET_SSID" imode bss amode open bssid "$best_bssid" >/dev/null 2>&1

    sleep 5
    stopservice wan
    sleep 5
    startservice wan
    sleep 15
}

locked

if wan_looks_healthy; then
    clear_fail
    log "healthy: ip=$WAN_IP gw=$WAN_GW"
    exit 0
fi

failnum="$(inc_fail)"
log "unhealthy sample $failnum/$FAIL_THRESHOLD: ip=${WAN_IP:-none} gw=${WAN_GW:-none}"

if [ "$failnum" -lt "$FAIL_THRESHOLD" ]; then
    log "below threshold; no action"
    exit 0
fi

safe_wan_restart

if wan_looks_healthy; then
    clear_fail
    log "recovered after WAN restart"
    exit 0
fi

second_chance_force_join

if wan_looks_healthy; then
    clear_fail
    log "recovered after second-chance force join"
    exit 0
fi

log "still unhealthy after repair attempt"
exit 1