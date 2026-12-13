#!/bin/sh
# Khanway (Sajad Tunnel) - OpenWrt Installer
# Usage: ./install.sh root@192.168.1.30
set -e

TARGET="${1:-root@192.168.1.30}"
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==> Deploying Khanway to $TARGET ..."

ssh -o BatchMode=yes -o ConnectTimeout=8 "$TARGET" "mkdir -p /www/sajad-tunnel/cgi-bin /etc/v2ray-free /etc/nftables.d /etc/sysctl.d"

scp -O "$ROOT_DIR/web/index.html" "$TARGET:/www/sajad-tunnel/index.html"
scp -O "$ROOT_DIR/web/cgi-bin/api" "$TARGET:/www/sajad-tunnel/cgi-bin/api"
scp -O "$ROOT_DIR/web/cgi-bin/api_autoswitch.lua" "$TARGET:/www/sajad-tunnel/cgi-bin/api_autoswitch.lua"

scp -O "$ROOT_DIR"/openwrt/usr/sbin/* "$TARGET:/usr/sbin/"
scp -O "$ROOT_DIR"/openwrt/etc/init.d/* "$TARGET:/etc/init.d/"
scp -O "$ROOT_DIR"/openwrt/etc/nftables.d/* "$TARGET:/etc/nftables.d/"
scp -O "$ROOT_DIR"/openwrt/etc/sysctl.d/* "$TARGET:/etc/sysctl.d/"

ssh -o BatchMode=yes "$TARGET" '
chmod +x /www/sajad-tunnel/cgi-bin/api /www/sajad-tunnel/cgi-bin/api_autoswitch.lua
chmod +x /usr/sbin/uplink-auto /usr/sbin/free-vpn-watch /usr/sbin/free-auto-switch /usr/sbin/free-sub-update /usr/sbin/sajad-watchdog
chmod +x /etc/init.d/v2ray-free /etc/init.d/uplink-auto /etc/init.d/free-vpn-watch /etc/init.d/free-auto-switch /etc/init.d/sajad-watchdog

uci set uhttpd.sajad_tunnel=uhttpd
uci set uhttpd.sajad_tunnel.listen_http="0.0.0.0:8888"
uci set uhttpd.sajad_tunnel.home="/www/sajad-tunnel"
uci set uhttpd.sajad_tunnel.cgi_prefix="/cgi-bin"
uci set uhttpd.sajad_tunnel.script_timeout="60"
uci set uhttpd.sajad_tunnel.network_timeout="30"
uci set uhttpd.sajad_tunnel.rfc1918_filter="0"
uci commit uhttpd

sysctl -p /etc/sysctl.d/99-sajad-bbr.conf 2>/dev/null || true
/etc/init.d/firewall reload
/etc/init.d/uhttpd restart

for svc in uplink-auto free-vpn-watch free-auto-switch sajad-watchdog; do
    /etc/init.d/$svc enable
    /etc/init.d/$svc restart
done

(crontab -l 2>/dev/null | grep -v "free-sub-update"; echo "0 */12 * * * /usr/sbin/free-sub-update") | crontab -
/etc/init.d/cron restart
'

echo "==> Done! Open http://${TARGET#*@}:8888 (default password: admin)"
