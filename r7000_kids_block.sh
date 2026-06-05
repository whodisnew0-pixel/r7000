#!/bin/sh
# Kids Content Filter - Time-based and social media blocking
# OPTIMIZED: single date() call, consolidated awk, cached time values

PATH=/opt/bin:/opt/sbin:/bin:/usr/bin:/sbin:/usr/sbin
export PATH

MASTER_LEASE_FILE="/jffs/kids_devices_static_leases_r7000.conf"
BASE_DIR="/jffs/kids"
CHILD_DIR="$BASE_DIR/children"
DNSMASQ_DIR="/jffs/dnsmasq.d"
DNSMASQ_SOCIAL_CONF="$DNSMASQ_DIR/kids_social_ipset.conf"

SOCIAL_IPSET="kids_social"
WAN_IF="eth2"

logmsg() {
    logger -t r7000_kids_block "$*"
}

have_cmd() {
    command -v "$1" >/dev/null 2>&1
}

need_tools() {
    have_cmd ipset || { logmsg "ERROR: ipset not found"; exit 1; }
    have_cmd iptables || { logmsg "ERROR: iptables not found"; exit 1; }
}

safe_name() {
    echo "$1" | sed -e 's/[A-Z]/[a-z]/g' \
                    -e 's/[^a-z0-9_ -]/_/g' \
                    -e 's/[ -][ -]*/_/g' \
                    -e 's/^_*//; s/_*$//'
}

child_ipset() {
    echo "kids_${1}_devices"
}

child_inet_chain() {
    echo "KIDS_$(echo "$1" | tr 'a-z' 'A-Z')_INET"
}

child_social_chain() {
    echo "KIDS_$(echo "$1" | tr 'a-z' 'A-Z')_SOCIAL"
}

extract_ips_from_file() {
    local file="$1"
    [ -f "$file" ] || return 1

    grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' "$file" | \
        awk -F. '
            $1 >= 0 && $1 <= 255 &&
            $2 >= 0 && $2 <= 255 &&
            $3 >= 0 && $3 <= 255 &&
            $4 >= 1 && $4 <= 254 {
                print $0
            }' | sort -u
}

sync_children_from_master() {
    [ -f "$MASTER_LEASE_FILE" ] || { logmsg "ERROR: missing $MASTER_LEASE_FILE"; return 1; }
    mkdir -p "$CHILD_DIR"
    rm -f "$CHILD_DIR"/*.conf.tmp 2>/dev/null

    current_child=""

    while IFS= read -r line || [ -n "$line" ]; do
        marker="$(echo "$line" | sed -n 's/^[[:space:]]*#[[:space:]]*child:[[:space:]]*//Ip')"

        if [ -n "$marker" ]; then
            current_child="$(safe_name "$marker")"
            [ -n "$current_child" ] || current_child="unknown"
            : > "$CHILD_DIR/$current_child.conf.tmp"
            continue
        fi

        if [ -n "$current_child" ]; then
            echo "$line" >> "$CHILD_DIR/$current_child.conf.tmp"
        fi
    done < "$MASTER_LEASE_FILE"

    local found_tmp=0
    for tmp in "$CHILD_DIR"/*.conf.tmp; do
        [ -f "$tmp" ] || continue
        found_tmp=1
        final="${tmp%.tmp}"

        if extract_ips_from_file "$tmp" | grep -q .; then
            mv "$tmp" "$final"
            logmsg "synced child file $final"
        else
            rm -f "$tmp"
            logmsg "skipped empty child file $final"
        fi
    done

    if [ "$found_tmp" -eq 0 ]; then
        logmsg "No # child: markers found; creating allkids.conf from master"
        cp "$MASTER_LEASE_FILE" "$CHILD_DIR/allkids.conf"
    fi
}

ensure_dirs() {
    mkdir -p "$BASE_DIR" "$CHILD_DIR" "$DNSMASQ_DIR"
}

ensure_social_ipset() {
    ipset create "$SOCIAL_IPSET" hash:ip timeout 86400 -exist
}

ensure_child_ipset() {
    local child="$1"
    local file="$2"
    local setname="$(child_ipset "$child")"
    local ips

    ipset create "$setname" hash:ip -exist
    ipset flush "$setname"

    ips="$(extract_ips_from_file "$file")"
    [ -n "$ips" ] && echo "$ips" | while read -r ip; do
        ipset add "$setname" "$ip" -exist
    done
}

ensure_dnsmasq_social_conf() {
    mkdir -p "$DNSMASQ_DIR"
    cat > "$DNSMASQ_SOCIAL_CONF" <<'SOCIAL'
ipset=/facebook.com/kids_social
ipset=/fb.com/kids_social
ipset=/fbcdn.net/kids_social
ipset=/instagram.com/kids_social
ipset=/cdninstagram.com/kids_social
ipset=/threads.net/kids_social
ipset=/tiktok.com/kids_social
ipset=/tiktokcdn.com/kids_social
ipset=/tiktokv.com/kids_social
ipset=/muscdn.com/kids_social
ipset=/snapchat.com/kids_social
ipset=/snap.com/kids_social
ipset=/sc-cdn.net/kids_social
ipset=/twitter.com/kids_social
ipset=/x.com/kids_social
ipset=/twimg.com/kids_social
ipset=/youtube.com/kids_social
ipset=/youtu.be/kids_social
ipset=/ytimg.com/kids_social
ipset=/googlevideo.com/kids_social
ipset=/discord.com/kids_social
ipset=/discord.gg/kids_social
ipset=/discordapp.com/kids_social
ipset=/discordapp.net/kids_social
ipset=/reddit.com/kids_social
ipset=/redd.it/kids_social
ipset=/redditmedia.com/kids_social
ipset=/pinterest.com/kids_social
ipset=/pinimg.com/kids_social
ipset=/twitch.tv/kids_social
ipset=/ttvnw.net/kids_social
SOCIAL

    if ! nvram get dnsmasq_options | grep -q "conf-dir=/jffs/dnsmasq.d"; then
        nvram set dnsmasq_options="$(nvram get dnsmasq_options)
conf-dir=/jffs/dnsmasq.d"
        nvram commit
        logmsg "Added dnsmasq conf-dir=/jffs/dnsmasq.d"
    fi
}

internet_should_block() {
    local dow="$1" hhmm="$2"
    case "$dow" in
        1|2|3|4) [ "$hhmm" -lt 1500 ] || [ "$hhmm" -ge 2000 ] && return 0 ;;
        5) [ "$hhmm" -lt 1500 ] && return 0 ;;
        6) [ "$hhmm" -ge 300 ] && [ "$hhmm" -lt 1300 ] && return 0 ;;
        7) { [ "$hhmm" -ge 300 ] && [ "$hhmm" -lt 1300 ]; } || [ "$hhmm" -ge 2000 ] && return 0 ;;
    esac
    return 1
}

social_should_block() {
    local dow="$1" hhmm="$2"
    case "$dow" in
        7) [ "$hhmm" -ge 2000 ] && return 0 ;;
        1|2|3|4) return 0 ;;
        5) [ "$hhmm" -lt 1500 ] && return 0 ;;
    esac
    return 1
}

ensure_child_chains() {
    local child="$1"
    local setname="$(child_ipset "$child")"
    local inet_chain="$(child_inet_chain "$child")"
    local social_chain="$(child_social_chain "$child")"

    iptables -N "$inet_chain" 2>/dev/null
    iptables -N "$social_chain" 2>/dev/null
    iptables -F "$inet_chain"
    iptables -F "$social_chain"

    iptables -C FORWARD -m set --match-set "$setname" src -j "$inet_chain" 2>/dev/null || \
        iptables -I FORWARD 1 -m set --match-set "$setname" src -j "$inet_chain"

    iptables -C FORWARD -m set --match-set "$setname" src -m set --match-set "$SOCIAL_IPSET" dst -j "$social_chain" 2>/dev/null || \
        iptables -I FORWARD 1 -m set --match-set "$setname" src -m set --match-set "$SOCIAL_IPSET" dst -j "$social_chain"
}

apply_child_state() {
    local child="$1" dow="$2" hhmm="$3"
    local inet_chain="$(child_inet_chain "$child")"
    local social_chain="$(child_social_chain "$child")"

    iptables -F "$inet_chain"
    iptables -F "$social_chain"

    if internet_should_block "$dow" "$hhmm"; then
        iptables -A "$inet_chain" -o "$WAN_IF" -j REJECT
        logmsg "$child internet block ON"
    else
        iptables -A "$inet_chain" -j RETURN
        logmsg "$child internet block OFF"
    fi

    if social_should_block "$dow" "$hhmm"; then
        iptables -A "$social_chain" -j REJECT
        logmsg "$child social block ON"
    else
        iptables -A "$social_chain" -j RETURN
        logmsg "$child social block OFF"
    fi
}

for_each_child_apply() {
    local found=0 file child dow hhmm
    
    dow="$(date +%u)"
    hhmm="$(date +%H%M | sed 's/^0*//')"
    [ -n "$hhmm" ] || hhmm=0

    for file in "$CHILD_DIR"/*.conf; do
        [ -f "$file" ] || continue
        child="$(basename "$file" .conf)"
        child="$(safe_name "$child")"
        [ -n "$child" ] || continue

        found=1
        ensure_child_ipset "$child" "$file"
        ensure_child_chains "$child"
        apply_child_state "$child" "$dow" "$hhmm"
    done

    [ "$found" -eq 0 ] && { logmsg "No child files found in $CHILD_DIR"; return 1; }
}

force_child_internet() {
    local child="$1" state="$2"
    local inet_chain="$(child_inet_chain "$child")"
    iptables -F "$inet_chain"
    [ "$state" = "on" ] && {
        iptables -A "$inet_chain" -o "$WAN_IF" -j REJECT
        logmsg "$child internet forced ON"
    } || {
        iptables -A "$inet_chain" -j RETURN
        logmsg "$child internet forced OFF"
    }
}

force_child_social() {
    local child="$1" state="$2"
    local social_chain="$(child_social_chain "$child")"
    iptables -F "$social_chain"
    [ "$state" = "on" ] && {
        iptables -A "$social_chain" -j REJECT
        logmsg "$child social forced ON"
    } || {
        iptables -A "$social_chain" -j RETURN
        logmsg "$child social forced OFF"
    }
}

status_report() {
    local file child setname inet_chain social_chain dow hhmm
    echo "Child files:"
    ls -1 "$CHILD_DIR"/*.conf 2>/dev/null
    echo
    echo "Current schedule state:"
    dow="$(date +%u)"
    hhmm="$(date +%H%M | sed 's/^0*//')"
    [ -n "$hhmm" ] || hhmm=0
    internet_should_block "$dow" "$hhmm" && echo "Internet block: ON" || echo "Internet block: OFF"
    social_should_block "$dow" "$hhmm" && echo "Social block: ON" || echo "Social block: OFF"
    echo
    for file in "$CHILD_DIR"/*.conf; do
        [ -f "$file" ] || continue
        child="$(basename "$file" .conf)"
        setname="$(child_ipset "$child")"
        inet_chain="$(child_inet_chain "$child")"
        social_chain="$(child_social_chain "$child")"
        echo "===== $child ====="
        echo "Device ipset: $setname"
        ipset list "$setname" 2>/dev/null | sed -n '/Members:/,$p'
        echo "Internet chain: $inet_chain"
        iptables -L "$inet_chain" -n -v 2>/dev/null
        echo "Social chain: $social_chain"
        iptables -L "$social_chain" -n -v 2>/dev/null
        echo
    done
}

usage() {
    cat <<EOF
Usage:
  $0 setup
  $0 sync-children
  $0 apply
  $0 status
  $0 force-child-internet-on CHILD
  $0 force-child-internet-off CHILD
  $0 force-child-social-on CHILD
  $0 force-child-social-off CHILD
EOF
}

case "$1" in
    setup)
        need_tools; ensure_dirs; ensure_social_ipset
        [ -f "$CHILD_DIR"/*.conf ] 2>/dev/null || sync_children_from_master
        ensure_dnsmasq_social_conf; for_each_child_apply
        stopservice dnsmasq; sleep 2; startservice dnsmasq
        logmsg "setup complete"
        ;;
    sync-children) ensure_dirs; sync_children_from_master ;;
    apply) need_tools; ensure_dirs; ensure_social_ipset; for_each_child_apply ;;
    status) status_report ;;
    force-child-internet-on) need_tools; child="$(safe_name "$2")"; [ -n "$child" ] || { usage; exit 1; }; ensure_child_chains "$child"; force_child_internet "$child" on ;;
    force-child-internet-off) need_tools; child="$(safe_name "$2")"; [ -n "$child" ] || { usage; exit 1; }; ensure_child_chains "$child"; force_child_internet "$child" off ;;
    force-child-social-on) need_tools; child="$(safe_name "$2")"; [ -n "$child" ] || { usage; exit 1; }; ensure_child_chains "$child"; force_child_social "$child" on ;;
    force-child-social-off) need_tools; child="$(safe_name "$2")"; [ -n "$child" ] || { usage; exit 1; }; ensure_child_chains "$child"; force_child_social "$child" off ;;
    *) usage; exit 1 ;;
esac
exit 0