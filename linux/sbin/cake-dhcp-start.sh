#!/bin/bash
[ -f /etc/router-cake.env ] && . /etc/router-cake.env

detect_iface() {
    local iface
    iface="$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')"
    if [ -z "$iface" ]; then
        iface="$(ip -4 addr show up 2>/dev/null | grep -v ' lo' | grep -v '127.0.0.1' | awk '/inet / {print $NF; exit}')"
    fi
    echo "${iface:-eth0}"
}

detect_ip() {
    local iface="$1"
    local ip
    ip="$(ip -4 addr show dev "$iface" 2>/dev/null | awk '/inet / {print $2; exit}' | cut -d/ -f1)"
    echo "${ip:-192.168.1.10}"
}

IFACE="${CAKE_IFACE:-$(detect_iface)}"
ROUTER_IP="${ROUTER_IP:-192.168.1.1}"
PREFIX="$(echo "$ROUTER_IP" | cut -d. -f1-3)"
GATEWAY_IP="${CAKE_GATEWAY_IP:-$(detect_ip "$IFACE")}"

echo "Starting CAKE DHCP (dnsmasq) on $IFACE with gateway $GATEWAY_IP (router $ROUTER_IP)..."

exec /usr/sbin/dnsmasq \
    --keep-in-foreground \
    --port=0 \
    --interface="$IFACE" \
    --bind-dynamic \
    --dhcp-broadcast \
    --dhcp-range="${PREFIX}.100,${PREFIX}.200,255.255.255.0,5m" \
    --conf-dir=/etc/dnsmasq-cake.d \
    --dhcp-option="tag:vip,3,$ROUTER_IP" \
    --dhcp-option="tag:!vip,3,$GATEWAY_IP" \
    --dhcp-option=6,1.1.1.1,1.0.0.1 \
    --dhcp-authoritative \
    --dhcp-leasefile=/var/lib/misc/dnsmasq.leases
