#!/bin/sh
# Khan Way - Universal One-Line OpenWrt Installer
# Run directly on your OpenWrt router:
#   sh setup.sh
# Or install remotely from GitHub Release tarball.
set -e

REPO_RAW="${KHANWAY_REPO:-https://raw.githubusercontent.com/SajadAbdollahi/khanway/main}"
SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo "")"

echo "============================================"
echo "   ⚡ Khan Way — OpenWrt Installer"
echo "============================================"

if [ ! -f /etc/openwrt_release ]; then
    echo "Error: This script must be run on an OpenWrt router."
    exit 1
fi

. /etc/openwrt_release
echo "Detected: $DISTRIB_DESCRIPTION ($DISTRIB_ARCH)"

# 1. Install dependencies (supports both opkg and apk)
echo "==> Checking & installing required packages..."
PKGS="lua luci-lib-jsonc curl coreutils-base64 kmod-nft-tproxy kmod-tcp-bbr"
if command -v apk >/dev/null 2>&1; then
    apk update || true
    for p in $PKGS; do apk add "$p" || true; done
elif command -v opkg >/dev/null 2>&1; then
    opkg update || true
    for p in $PKGS; do opkg install "$p" || true; done
fi

if [ ! -x /usr/bin/xray ]; then
    echo "NOTE: /usr/bin/xray not found. Attempting to install xray-core..."
    if command -v apk >/dev/null 2>&1; then
        apk add xray-core || true
    elif command -v opkg >/dev/null 2>&1; then
        opkg install xray-core || true
    fi
fi

# 2. Prepare directories
mkdir -p /www/sajad-tunnel/cgi-bin /etc/v2ray-free /etc/nftables.d /etc/sysctl.d /usr/share/xray

fetch_or_copy() {
    local rel="$1"
    local dst="$2"
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/$rel" ]; then
        cp "$SCRIPT_DIR/$rel" "$dst"
    else
        curl -fsSL "$REPO_RAW/$rel" -o "$dst"
    fi
}

echo "==> Installing Khan Way Web UI & API..."
fetch_or_copy "web/index.html" "/www/sajad-tunnel/index.html"
fetch_or_copy "web/cgi-bin/api" "/www/sajad-tunnel/cgi-bin/api"
fetch_or_copy "web/cgi-bin/api_autoswitch.lua" "/www/sajad-tunnel/cgi-bin/api_autoswitch.lua"
chmod +x /www/sajad-tunnel/cgi-bin/api /www/sajad-tunnel/cgi-bin/api_autoswitch.lua

echo "==> Installing daemons, firewall, and BBR tuning..."
for f in free-vpn-watch free-auto-switch free-sub-update sajad-watchdog; do
    fetch_or_copy "openwrt/usr/sbin/$f" "/usr/sbin/$f"
    chmod +x "/usr/sbin/$f"
done

for f in v2ray-free free-vpn-watch free-auto-switch sajad-watchdog; do
    fetch_or_copy "openwrt/etc/init.d/$f" "/etc/init.d/$f"
    chmod +x "/etc/init.d/$f"
done

fetch_or_copy "openwrt/etc/nftables.d/99-free-tproxy.nft" "/etc/nftables.d/99-free-tproxy.nft"
fetch_or_copy "openwrt/etc/sysctl.d/99-sajad-bbr.conf" "/etc/sysctl.d/99-sajad-bbr.conf"

# 3. Create isolated "free" network + DHCP + firewall + Wi-Fi if not present
if ! uci -q get network.free >/dev/null 2>&1; then
    echo "==> Creating 'free' subnet (192.168.10.1/24)..."
    uci set network.br_free_dev=device
    uci set network.br_free_dev.name="br-free"
    uci set network.br_free_dev.type="bridge"
    uci set network.br_free_dev.bridge_empty="1"

    uci set network.free=interface
    uci set network.free.device="br-free"
    uci set network.free.proto="static"
    uci set network.free.ipaddr="192.168.10.1"
    uci set network.free.netmask="255.255.255.0"
    uci set network.free.ip6assign="0"
    uci commit network

    uci set dhcp.free=dhcp
    uci set dhcp.free.interface="free"
    uci set dhcp.free.start="100"
    uci set dhcp.free.limit="100"
    uci set dhcp.free.leasetime="12h"
    uci set dhcp.free.ignore="0"
    uci set dhcp.free.ra="disabled"
    uci set dhcp.free.dhcpv6="disabled"
    uci add_list dhcp.free.dhcp_option="6,1.1.1.1"
    uci commit dhcp

    uci set firewall.free_zone=zone
    uci set firewall.free_zone.name="free"
    uci set firewall.free_zone.network="free"
    uci set firewall.free_zone.input="ACCEPT"
    uci set firewall.free_zone.output="ACCEPT"
    uci set firewall.free_zone.forward="ACCEPT"
    uci set firewall.free_fwd=forwarding
    uci set firewall.free_fwd.src="free"
    uci set firewall.free_fwd.dest="lan"
    uci set firewall.free_fwd_wan=forwarding
    uci set firewall.free_fwd_wan.src="free"
    uci set firewall.free_fwd_wan.dest="wan"
    uci commit firewall
fi

if ! uci -q get wireless.free_wifi >/dev/null 2>&1; then
    RADIO_2G="$(uci show wireless 2>/dev/null | awk -F. '/\.band=.2g./{print $2; exit}')"
    [ -z "$RADIO_2G" ] && RADIO_2G="radio0"
    echo "==> Creating 'free' Wi-Fi on $RADIO_2G (default password: khanway123)..."
    uci set wireless.free_wifi=wifi-iface
    uci set wireless.free_wifi.device="$RADIO_2G"
    uci set wireless.free_wifi.network="free"
    uci set wireless.free_wifi.mode="ap"
    uci set wireless.free_wifi.ssid="free"
    uci set wireless.free_wifi.encryption="psk2"
    uci set wireless.free_wifi.key="khanway123"
    uci set wireless.free_wifi.multicast_to_unicast="0"
    uci set wireless.free_wifi.isolate="0"
    uci commit wireless
fi

# 4. Configure uhttpd on port 8888
uci set uhttpd.sajad_tunnel=uhttpd
uci set uhttpd.sajad_tunnel.listen_http="0.0.0.0:8888"
uci set uhttpd.sajad_tunnel.home="/www/sajad-tunnel"
uci set uhttpd.sajad_tunnel.cgi_prefix="/cgi-bin"
uci set uhttpd.sajad_tunnel.script_timeout="60"
uci set uhttpd.sajad_tunnel.network_timeout="30"
uci set uhttpd.sajad_tunnel.rfc1918_filter="0"
uci commit uhttpd

# 5. Sysupgrade persistence
for p in /www/sajad-tunnel /etc/v2ray-free /etc/init.d/v2ray-free /etc/init.d/free-vpn-watch /etc/init.d/free-auto-switch /etc/init.d/sajad-watchdog /usr/sbin/free-vpn-watch /usr/sbin/free-auto-switch /usr/sbin/free-sub-update /usr/sbin/sajad-watchdog /etc/nftables.d/99-free-tproxy.nft /etc/sysctl.d/99-sajad-bbr.conf; do
    grep -qxF "$p" /etc/sysupgrade.conf 2>/dev/null || echo "$p" >> /etc/sysupgrade.conf
done

# 6. Apply & start services
modprobe tcp_bbr 2>/dev/null || true
sysctl -p /etc/sysctl.d/99-sajad-bbr.conf 2>/dev/null || true
/etc/init.d/network reload
/etc/init.d/dnsmasq restart
/etc/init.d/firewall reload
wifi reload 2>/dev/null || true
/etc/init.d/uhttpd restart

for svc in free-vpn-watch free-auto-switch sajad-watchdog; do
    /etc/init.d/$svc enable
    /etc/init.d/$svc restart
done

(crontab -l 2>/dev/null | grep -v "free-sub-update"; echo "0 */12 * * * /usr/sbin/free-sub-update") | crontab -
/etc/init.d/cron restart

LAN_IP="$(uci -q get network.lan.ipaddr || echo '192.168.1.1')"
echo "============================================"
echo "   ✅ Khan Way Installed Successfully!"
echo "   Panel URL: http://${LAN_IP}:8888"
echo "   Default Panel Password: admin"
echo "   'free' Wi-Fi Password:  khanway123"
echo "============================================"
