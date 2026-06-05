#!/bin/sh
# Bridge Watchdog - Maintains br1 (IoT) bridge configuration
# OPTIMIZED: consolidated checks, single-pass parsing, reduced subshells
# CORRECTED: br1 is 192.168.37.0/27

PATH=/bin:/usr/bin:/sbin:/usr/sbin
LOG="/jffs/logs/r7000_bridge_watchdog.log"
MACFILE="/jffs/scripts/r7000_br1.mac"

BR1="br1"
BR1_IP="192.168.37.1"
BR1_MASK="255.255.255.224"      # CORRECTED: /27 not /24

BR1_MEMBERS="wl0.1 vlan3"

mkdir -p /jffs/logs /jffs/scripts

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') r7000_bridge_watchdog: $*" >> "$LOG"
    logger -t r7000_bridge_watchdog "$*"
}

bridge_exists() {
    brctl show "$1" >/dev/null 2>&1
}

member_exists() {
    ifconfig "$1" >/dev/null 2>&1
}

member_in_bridge() {
    brctl show "$1" 2>/dev/null | grep -qw "$2"
}

ensure_bridge() {
    local br="$1"
    bridge_exists "$br" && return 0
    
    brctl addbr "$br"
    log "created bridge $br"
}

ensure_member() {
    local br="$1"
    local member="$2"

    if ! member_exists "$member"; then
        log "member $member does not exist; skipping"
        return 0
    fi

    member_in_bridge "$br" "$member" && return 0

    brctl addif "$br" "$member" 2>/dev/null && log "added $member to $br"
    ifconfig "$member" 0.0.0.0 up 2>/dev/null
}

ensure_ip() {
    local br="$1"
    local ipaddr="$2"
    local mask="$3"
    local current

    current="$(ifconfig "$br" 2>/dev/null | awk '/inet addr:/ {
        sub("addr:", "", $2)
        print $2
        exit
    }')"
    
    if [ "$current" = "$ipaddr" ]; then
        ifconfig "$br" up 2>/dev/null
        return 0
    fi

    ifconfig "$br" "$ipaddr" netmask "$mask" up
    log "set $br to $ipaddr/$mask"
}

ensure_br1_mac() {
    local mac current

    if [ ! -f "$MACFILE" ]; then
        echo "02:70:00:37:01:24" > "$MACFILE"
        log "created fallback br1 MAC file"
    fi

    mac="$(cat "$MACFILE" 2>/dev/null)"
    
    if [ "${mac#02:}" = "$mac" ]; then
        log "invalid br1 MAC in $MACFILE; leaving current MAC unchanged"
        return 0
    fi

    current="$(cat /sys/class/net/$BR1/address 2>/dev/null)"
    if [ "$current" = "$mac" ]; then
        return 0
    fi

    ifconfig "$BR1" hw ether "$mac" 2>/dev/null && log "set $BR1 MAC to $mac"
}

ensure_bridge "$BR1"
ensure_br1_mac

for m in $BR1_MEMBERS; do
    ensure_member "$BR1" "$m"
done

ensure_ip "$BR1" "$BR1_IP" "$BR1_MASK"

log "bridge check complete"
exit 0