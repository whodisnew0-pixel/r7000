#!/bin/sh
# Firewall Watchdog - Ensures minimal-safe firewall rules are in place
# OPTIMIZED: Already well-optimized
# CORRECTED SUBNETS:
# - Main LAN (br0): 192.168.34.32/27
# - IoT LAN (br1): 192.168.37.0/27

PATH=/bin:/usr/bin:/sbin:/usr/sbin
LOG="/jffs/logs/r7000_firewall_watchdog.log"

WAN_IF="eth2"
LAN_IF="br0"
IOT_IF="br1"

LAN_NET="192.168.34.32/27"      # Main LAN: .33 is router, .34-.62 usable
IOT_NET="192.168.37.0/27"        # IoT LAN: .1 is router, .2-.30 usable

mkdir -p /jffs/logs

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') r7000_firewall_watchdog: $*" >> "$LOG"
    logger -t r7000_firewall_watchdog "$*"
}

ipt_has_filter() {
    chain="$1"
    shift
    iptables -S "$chain" 2>/dev/null | grep -F -- "$*" >/dev/null 2>&1
}

ipt_has_nat() {
    chain="$1"
    shift
    iptables -t nat -S "$chain" 2>/dev/null | grep -F -- "$*" >/dev/null 2>&1
}

add_filter_if_missing() {
    chain="$1"
    shift
    spec="$*"

    if ipt_has_filter "$chain" "-A $chain $spec"; then
        return 0
    fi

    iptables -A "$chain" $spec
    log "added filter rule: $chain $spec"
}

add_nat_if_missing() {
    chain="$1"
    shift
    spec="$*"

    if ipt_has_nat "$chain" "-A $chain $spec"; then
        return 0
    fi

    iptables -t nat -A "$chain" $spec
    log "added nat rule: $chain $spec"
}

echo 1 > /proc/sys/net/ipv4/ip_forward

# NAT both LANs out WAN
add_nat_if_missing POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE
add_nat_if_missing POSTROUTING -s "$IOT_NET" -o "$WAN_IF" -j MASQUERADE

# Allow established return traffic
add_filter_if_missing FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT

# Allow LAN and IoT internet
add_filter_if_missing FORWARD -i "$LAN_IF" -o "$WAN_IF" -j ACCEPT
add_filter_if_missing FORWARD -i "$IOT_IF" -o "$WAN_IF" -j ACCEPT

# Allow main LAN to initiate to IoT
add_filter_if_missing FORWARD -i "$LAN_IF" -o "$IOT_IF" -j ACCEPT

# Block IoT from initiating to main LAN
add_filter_if_missing FORWARD -i "$IOT_IF" -o "$LAN_IF" -j DROP

log "firewall minimal-safe check complete"
exit 0