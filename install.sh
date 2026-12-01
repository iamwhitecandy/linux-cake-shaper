#!/bin/bash
set -e

if [ "$EUID" -ne 0 ]; then
  echo "Please run as root: sudo ./install.sh [iface] [router_ip] [gateway_ip]"
  exit 1
fi

DIR="$(cd "$(dirname "$0")" && pwd)"

DEFAULT_IFACE=$(ip route | awk '/^default/ {print $5; exit}')
DEFAULT_GW=$(ip route | awk '/^default/ {print $3; exit}')
DEFAULT_IP=$(ip -4 addr show dev "$DEFAULT_IFACE" | awk '/inet / {split($2,a,"/"); print a[1]; exit}')

IFACE="${1:-$DEFAULT_IFACE}"
ROUTER_IP="${2:-$DEFAULT_GW}"
GATEWAY_IP="${3:-$DEFAULT_IP}"
PREFIX=$(echo "$ROUTER_IP" | cut -d. -f1-3)
SUBNET="${PREFIX}.0/24"

echo "Installing Router-CAKE Traffic Shaper"
echo "  Interface  : $IFACE"
echo "  Router IP  : $ROUTER_IP"
echo "  Gateway IP : $GATEWAY_IP"
echo "  Subnet     : $SUBNET"
echo ""

apt-get update -qq
apt-get install -y dnsmasq iproute2 iptables iw python3

systemctl stop dnsmasq 2>/dev/null || true
systemctl disable dnsmasq 2>/dev/null || true

mkdir -p /etc/dnsmasq-cake.d /var/lib/misc
touch /etc/dnsmasq-cake.d/whitelist.conf

install -m 755 "$DIR/linux/sbin/cake-shaper.sh" /usr/local/sbin/cake-shaper.sh
install -m 755 "$DIR/linux/sbin/cake-dhcp-start.sh" /usr/local/sbin/cake-dhcp-start.sh
install -m 755 "$DIR/linux/sbin/huawei-dhcp-toggle.py" /usr/local/sbin/huawei-dhcp-toggle.py
install -m 755 "$DIR/linux/bin/enable-cake" /usr/local/bin/enable-cake
install -m 755 "$DIR/linux/bin/restore-router" /usr/local/bin/restore-router
install -m 755 "$DIR/linux/bin/cake-vip" /usr/local/bin/cake-vip
install -m 755 "$DIR/linux/bin/cake-top" /usr/local/bin/cake-top
install -m 755 "$DIR/linux/bin/cake-top-all" /usr/local/bin/cake-top-all
install -m 755 "$DIR/linux/bin/cake-watch" /usr/local/bin/cake-watch

if [ ! -f /etc/router-cake.env ]; then
  cat > /etc/router-cake.env <<EOF
CAKE_IFACE=$IFACE
CAKE_SUBNET=$SUBNET
CAKE_GATEWAY_IP=$GATEWAY_IP
ROUTER_IP=$ROUTER_IP
ROUTER_USER=admin
ROUTER_PASS=
EOF
  chmod 600 /etc/router-cake.env
fi

install -m 644 "$DIR/linux/systemd/cake-dhcp.service" /etc/systemd/system/cake-dhcp.service
install -m 644 "$DIR/linux/systemd/cake-failsafe-shutdown.service" /etc/systemd/system/cake-failsafe-shutdown.service
systemctl daemon-reload
systemctl enable cake-failsafe-shutdown.service

# Prevent laptop from sleeping on lid close or inactivity
sed -i 's/^#*HandleLidSwitch=.*/HandleLidSwitch=ignore/' /etc/systemd/logind.conf
sed -i 's/^#*HandleLidSwitchExternalPower=.*/HandleLidSwitchExternalPower=ignore/' /etc/systemd/logind.conf
sed -i 's/^IgnoreLid=.*/IgnoreLid=true/' /etc/UPower/UPower.conf 2>/dev/null || true
systemctl restart upower 2>/dev/null || true
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null || true
powerprofilesctl set performance 2>/dev/null || true

echo ""
echo "Installation complete."
echo "Set ROUTER_PASS in /etc/router-cake.env if using a Huawei HiLink router."
echo "Run 'enable-cake 20mbit' to start shaping, or 'cake-vip' to manage VIP devices."
