# ⚡ Khan Way

**Khan Way** is an ultra-lightweight, zero-Node.js **OpenWrt Transparent Proxy, Multi-Node Manager, and Smart Failover Suite** with an **iOS Dark Liquid Glass** Web UI (`uhttpd` + `Lua` + `Xray-core` + `nftables` + `Google BBR`).

Built specifically for resource-constrained OpenWrt routers (tested on **Google WiFi / IPQ4019**, OpenWrt `23.05.5`), it turns a secondary router into an intelligent dual-mode gateway:

- **Main Wi-Fi (`5 GHz` / `2.4 GHz`):** Clean Layer-2 bridge to your primary modem for full LAN discovery (smart home IoT, AirDrop, iPhone Mirroring) with automatic **Wired ↔ Wi-Fi Repeater Failover**.
- **Dedicated VPN Wi-Fi (`free`) + Shared LAN Proxy (`:10808` SOCKS5 / `:10809` HTTP):** Transparently routes international traffic through Xray while bypassing Iranian/local domains & IPs directly.

---

## ✨ Key Features

### 🌐 Networking & Performance
- **Automatic Wired ↔ Wi-Fi Failover (`uplink-auto`):**
  - Plug in an Ethernet cable on `wan` → switches to a true **Layer-2 Bridge** (disabling `relayd` and moving 2.4 GHz to Channel `11` to avoid interference).
  - Unplug the cable → automatically falls back to **Wi-Fi STA + `relayd`** (Channel `6`) in ~4 seconds.
- **Google BBR + 4 MB TCP Buffers (`99-sajad-bbr.conf`):** Enables `tcp_congestion_control=bbr`, `fq_codel`, `tcp_mtu_probing=1`, `tcp_fastopen=3`, and `4 MB` socket buffers for high-latency cellular/TD-LTE links.
- **On-Demand Xray (`free-vpn-watch`):** Automatically starts `xray-core` only when at least 1 Wi-Fi client is on `free` OR someone connects to the LAN proxy ports (`10808`/`10809`), and stops it ~15 seconds after everyone disconnects.
- **Health Check Watchdog (`sajad-watchdog`):** Guards against runaway test processes or high CPU load and keeps `uhttpd`, `uplink-auto`, and `free-vpn-watch` alive.

### ⚡ Khan Way Web Panel (`:8888`)
- **iOS Dark Mode Liquid Glass UI:** Lightweight static HTML/CSS/JS (`~37 KB`), responsive desktop segmented tabs + floating mobile bottom navigation bar (PWA-ready for iOS *Add to Home Screen*).
- **Multi-Protocol & Subscription Support:**
  - Supports `VLESS` (`XHTTP`, `WS`, `HTTPUpgrade`, `gRPC`, `Reality`, `ML-KEM-768`), `VMess`, `Trojan`, and `Shadowsocks`.
  - Supports both URI/Base64 subscriptions and **Xray JSON array subscriptions**, with automatic **12-hour cron refresh** (`free-sub-update`).
- **Public vs. ★ Special Connections & Per-Client Pinning:**
  - **Public** connections form the shared pool (sorted fastest-to-weakest, with unreachable nodes tucked into a collapsible section).
  - **★ Special** connections are excluded from auto-switching and can be pinned exclusively to specific devices by MAC/IP.
- **Smart Silent Auto-Switch (`free-auto-switch`):** Periodically checks the active Public node and silently switches to a faster Public node if speed drops below `0.60 Mbps` (with confirmation delay to prevent flapping).
- **Multi-Node Load Balancing:** Optional `leastLoad` + `observatory` balancing across the top 3 healthy Public nodes.
- **Iran Bypass & AdBlock:** Routes `geoip:ir`, `geosite:ir`, `ext:iran.dat:ir`, and `.ir` domains directly, with toggleable `geosite:category-ads-all` ad-blocking.
- **Connected Clients & Usage Tab:** Shows connected devices, detected device types (`iPhone`, `Mac`, `Android`, etc.), `🔌 Proxy` usage tags, custom device renaming, MAC blocking (`nftables`), and separated **Tunneled vs. Direct** byte counters via Xray `StatsService`.
- **Panel Lock, Backup/Restore & Live Logs:** Password-protected panel (`admin` by default), one-click JSON export/import, `free` Wi-Fi SSID/password editor, and live filtered system logs.

---

## 📁 Project Structure

```text
khanway/
├── install.sh                       # One-command SSH deployer for OpenWrt
├── LICENSE                          # MIT License
├── web/
│   ├── index.html                   # iOS Dark Liquid Glass Web UI
│   └── cgi-bin/
│       ├── api                      # Lua CGI backend (profiles, stats, auth, nftables)
│       └── api_autoswitch.lua       # Smart silent auto-switcher logic
└── openwrt/
    ├── usr/sbin/
    │   ├── uplink-auto              # Wired L2 Bridge <-> Wi-Fi STA failover
    │   ├── free-vpn-watch           # On-demand Xray watcher (Wi-Fi + ports 10808/10809)
    │   ├── free-auto-switch         # Background slow-node switcher daemon
    │   ├── free-sub-update          # 12h subscription updater
    │   └── sajad-watchdog           # Health check & process guard
    ├── etc/init.d/                  # procd init scripts
    ├── etc/nftables.d/
    │   └── 99-free-tproxy.nft       # TPROXY + QUIC reject + proxy port hit counter
    └── etc/sysctl.d/
        └── 99-sajad-bbr.conf        # Google BBR & 4MB TCP buffer tuning
```

---

## 🚀 Quick Start (Easy Install for Everyone)

### Option 1: Install from GitHub Release (Recommended)
SSH into your OpenWrt router (`ssh root@192.168.1.1`) and run:

```sh
wget -O /tmp/khanway.tar.gz https://github.com/SajadAbdollahi/khanway/releases/latest/download/khanway-v1.0.0.tar.gz
mkdir -p /tmp/khanway && tar -xzf /tmp/khanway.tar.gz -C /tmp/khanway
sh /tmp/khanway/setup.sh
```

### Option 2: One-Line Remote Install on OpenWrt
```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/SajadAbdollahi/khanway/main/setup.sh)"
```

### Option 3: Deploy from Your Mac/Linux PC via SSH
```bash
git clone https://github.com/SajadAbdollahi/khanway.git
cd khanway
chmod +x install.sh
./install.sh root@192.168.1.1
```

### After Installation
1. Open **`http://<your-router-ip>:8888`** in your browser.
2. Default panel password: **`admin`** *(change it via **🔒 Password** in the header)*.
3. Default `free` Wi-Fi password: **`khanway123`** *(change it in **⚙️ Settings & Logs**)*.
4. Add any `VLESS` / `VMess` / `Trojan` / `Shadowsocks` link or subscription URL and click **Use Public**.

---

## 📦 Creating a GitHub Release

This repository includes [`.github/workflows/release.yml`](.github/workflows/release.yml). To publish a new release automatically:

```bash
git tag v1.0.0
git push origin v1.0.0
```

### Shared LAN Proxy Ports
Any device on your LAN (`OpenWrt 5GH`, `OpenWrt-2.4`, or primary router) can use:
- **SOCKS5:** `<router-ip>:10808`
- **HTTP/HTTPS:** `<router-ip>:10809`

Connecting to either port wakes `xray-core` automatically if it was idle.

---

## 📄 License

[MIT](LICENSE)
