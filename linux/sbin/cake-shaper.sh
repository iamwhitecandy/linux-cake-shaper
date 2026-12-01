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

IFACE="${CAKE_IFACE:-$(detect_iface)}"
SUBNET="${CAKE_SUBNET:-192.168.1.0/24}"

if [ -n "$1" ]; then
    RATE="$1"
    echo "$RATE" > /etc/cake-rate.conf
elif [ -f /etc/cake-rate.conf ]; then
    RATE="$(cat /etc/cake-rate.conf)"
else
    RATE="20mbit"
fi

# Disable ICMP redirects and rp_filter so one-arm LAN routing works cleanly
sysctl -w net.ipv4.ip_forward=1 >/dev/null
sysctl -w net.ipv4.conf.all.send_redirects=0 >/dev/null
sysctl -w net.ipv4.conf.default.send_redirects=0 >/dev/null
sysctl -w "net.ipv4.conf.$IFACE.send_redirects=0" >/dev/null
sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
sysctl -w "net.ipv4.conf.$IFACE.rp_filter=0" >/dev/null

if [[ "$IFACE" == wl* ]]; then
    iw dev "$IFACE" set power_save off 2>/dev/null || true
fi
echo on > "/sys/class/net/$IFACE/device/power/control" 2>/dev/null || true
echo performance > /sys/module/pcie_aspm/parameters/policy 2>/dev/null || true
echo "PNP0C0D:00" > /sys/bus/platform/drivers/acpi-button/unbind 2>/dev/null || true

iptables -P FORWARD ACCEPT
iptables -t nat -C POSTROUTING -s "$SUBNET" ! -d "$SUBNET" -o "$IFACE" -j MASQUERADE 2>/dev/null || \
iptables -t nat -A POSTROUTING -s "$SUBNET" ! -d "$SUBNET" -o "$IFACE" -j MASQUERADE

for dev in /sys/class/net/*; do
    dev="$(basename "$dev")"
    if [ "$dev" != "lo" ] && [ "$dev" != "$IFACE" ]; then
        tc qdisc del dev "$dev" root 2>/dev/null || true
    fi
done

modprobe sch_cake 2>/dev/null || true
tc qdisc replace dev "$IFACE" root cake bandwidth "$RATE" besteffort nat wash
echo "CAKE active on $IFACE at $RATE"
