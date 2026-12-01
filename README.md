# Linux CAKE Shaper (Router-CAKE)

[English](#english) | [Русский](#русский)

## English

A transparent one-arm Linux LAN gateway and traffic shaper built on `tc` (`sch_cake`) and `dnsmasq` for consumer and 4G/LTE routers that lack proper SQM/QoS — with native DHCP automation for Huawei HiLink routers.

It eliminates bufferbloat under load, enforces fair per-flow bandwidth sharing across LAN clients, provides MAC-based VIP bypass directly through the upstream router, and includes a `systemd` shutdown failsafe to restore upstream DHCP automatically so the network is never left stranded.

### Architecture & Traffic Flow

```text
                        +---------------------------------------+
                        |     Upstream Router / 4G LTE Modem    |
                        |           (e.g. 192.168.1.1)          |
                        |      Built-in DHCP disabled when      |
                        |           shaping is active           |
                        +-------------------+-------------------+
                                            |
                             LAN (192.168.1.0/24)
                 +--------------------------+--------------------------+
                 |                                                     |
    [VIP clients: MAC in whitelist]                    [Standard clients: tag:!vip]
    DHCP Option 3 -> 192.168.1.1                       DHCP Option 3 -> 192.168.1.10
    Direct upstream route (unshaped)                                   |
                                                                       v
                                                       +-------------------------------+
                                                       |    Linux CAKE Gateway Host    |
                                                       |       (e.g. 192.168.1.10)     |
                                                       |                               |
                                                       | - dnsmasq (DHCP-only, 5m)     |
                                                       | - ip_forward + MASQUERADE NAT |
                                                       | - tc sch_cake (besteffort,    |
                                                       |   nat, wash)                  |
                                                       | - systemd failsafe shutdown   |
                                                       +---------------+---------------+
                                                                       |
                                                                 Shaped traffic
                                                                       |
                                                                       v
                                                       Upstream Router (192.168.1.1)
```

### How It Works

1. **One-arm gateway setup**: A Linux host (Ubuntu/Debian mini-PC, Raspberry Pi, or repurposed laptop) sits on the same LAN subnet with a static IP (e.g., `192.168.1.10`). `cake-shaper.sh` enables IPv4 forwarding, disables ICMP redirects and `rp_filter` for clean one-arm routing, configures `iptables` `MASQUERADE` for outbound non-LAN traffic, and attaches the kernel `sch_cake` root qdisc (`tc qdisc replace dev <iface> root cake bandwidth <rate> besteffort nat wash`).
2. **Authoritative DHCP steering (`dnsmasq`)**: Running `enable-cake` starts `cake-dhcp.service`, which runs `dnsmasq` in DHCP-only mode (`--port=0`, `--dhcp-authoritative`) with short 5-minute leases for fast gateway failover.
   - Regular clients (`tag:!vip`) receive DHCP Option 3 pointing to the Linux gateway (`192.168.1.10`), routing their traffic through `sch_cake`.
   - Whitelisted MAC addresses (`tag:vip`, managed in `/etc/dnsmasq-cake.d/whitelist.conf` via `cake-vip`) receive DHCP Option 3 pointing directly to the upstream router (`192.168.1.1`), bypassing the rate limit completely.
3. **Huawei HiLink API integration**: `huawei-dhcp-toggle.py` (Python 3 standard library only) automates disabling and re-enabling the router's built-in DHCP server over the HiLink XML API (`/api/webserver/SesTokInfo`, SHA-256 + Base64 `password_type=4` authentication, and idempotent state checks on `/api/dhcp/settings`). For non-Huawei routers, built-in DHCP can simply be toggled manually in the router UI.
4. **Boot persistence & shutdown failsafe (`systemd`)**:
   - `cake-dhcp.service` re-applies `cake-shaper.sh` via `ExecStartPre` on boot and restarts automatically if interrupted.
   - `cake-failsafe-shutdown.service` (`Before=shutdown.target reboot.target halt.target`, `RemainAfterExit=yes`) executes `huawei-dhcp-toggle.py 1` during host shutdown or reboot, handing DHCP back to the upstream router automatically.
   - `install.sh` and `cake-shaper.sh` also disable lid-switch sleep, suspend targets, Wi-Fi power-save, and PCIe ASPM so an old laptop can operate reliably as a headless appliance.

### Stack

- **Linux networking & services**: `tc` (`sch_cake`), `iptables` (NAT), `iproute2`, `dnsmasq`, `systemd`, `iw`
- **Python 3 (standard library only)**: `AF_PACKET` raw sockets for real-time per-client and per-service monitoring, `http.client` & `xml.etree.ElementTree` for Huawei HiLink XML API
- **Automation**: Bash (`install.sh`, gateway CLI), PowerShell (optional remote control and recovery from Windows over SSH)

### Repository Structure

- `install.sh` — installs system dependencies, scripts, `systemd` units, `/etc/router-cake.env`, and headless power-management tweaks.
- `router-cake.env.example` — environment configuration template for `/etc/router-cake.env`.
- `linux/bin/enable-cake` — enables CAKE shaping, starts `cake-dhcp.service`, disables Huawei router DHCP, or adjusts bandwidth live.
- `linux/bin/restore-router` — stops local DHCP, removes `tc` qdiscs across non-loopback interfaces, and restores upstream router DHCP.
- `linux/bin/cake-vip` — manages MAC-based VIP bypass entries in `/etc/dnsmasq-cake.d/whitelist.conf` and reloads `cake-dhcp.service`.
- `linux/bin/cake-top` — real-time per-client throughput monitor for shaped traffic (`AF_PACKET`).
- `linux/bin/cake-top-all` — unified status overview covering all LAN clients, VIP hosts, and Huawei LTE modem statistics.
- `linux/bin/cake-watch` — cumulative traffic analyzer by LAN device and remote service (reverse DNS + ipinfo lookup).
- `linux/sbin/cake-shaper.sh` — configures sysctl routing parameters, NAT, NIC power settings, and `sch_cake` qdisc.
- `linux/sbin/cake-dhcp-start.sh` — launches `dnsmasq` with `vip` / `!vip` gateway tagging.
- `linux/sbin/huawei-dhcp-toggle.py` — Huawei HiLink XML API client for toggling built-in router DHCP.
- `linux/systemd/` — `cake-dhcp.service` and `cake-failsafe-shutdown.service`.
- `windows/enable-cake.ps1`, `windows/restore-router.ps1` — remote CAKE activation over SSH and emergency router recovery from Windows.

### Installation & Configuration

1. Assign a static IP address to the Linux host within the router's LAN subnet (for example, `192.168.1.10`).
2. Run the installer (interface, router IP, and gateway IP are auto-detected or can be passed explicitly):
   ```bash
   sudo ./install.sh
   # or explicitly:
   sudo ./install.sh eth0 192.168.1.1 192.168.1.10
   ```
3. If using a Huawei HiLink router, set the admin password in `/etc/router-cake.env` (see `router-cake.env.example`):
   ```ini
   ROUTER_IP=192.168.1.1
   ROUTER_USER=admin
   ROUTER_PASS=YOUR_ROUTER_PASSWORD
   ```
   For routers from other vendors, disable built-in DHCP manually in the router's web interface.

### CLI Usage

On the Linux gateway:

```bash
# Enable CAKE shaping at 20 Mbit/s (or update bandwidth on the fly)
enable-cake 20mbit

# Live and cumulative traffic monitoring
cake-top
cake-top-all
cake-watch
cake-watch 192.168.1.105 --log

# Manage MAC-based VIP devices (direct upstream router gateway, no rate limit)
cake-vip
cake-vip add AA:BB:CC:DD:EE:FF WORKSTATION
cake-vip del AA:BB:CC:DD:EE:FF
cake-vip clear

# Disable shaping and restore built-in DHCP on the upstream router
restore-router
```

Remotely from Windows (parameters can be passed as arguments or via `CAKE_GATEWAY_HOST`, `CAKE_SSH_USER`, `ROUTER_IP`, `ROUTER_USER`, `ROUTER_PASS`):

```powershell
.\windows\enable-cake.ps1 -Rate 20mbit -GatewayHost 192.168.1.10 -SshUser user
.\windows\restore-router.ps1 -GatewayHost 192.168.1.10 -SshUser user -RouterIp 192.168.1.1
```

---

## Русский

Прозрачный LAN-шлюз и шейпер трафика на базе Linux (`sch_cake` + `dnsmasq`) для домашних роутеров без нормального SQM/QoS — в первую очередь 4G/LTE-роутеров Huawei HiLink.

Снижает задержки под нагрузкой (bufferbloat), делит канал между клиентами и позволяет вынести отдельные устройства в список VIP (прямой маршрут через роутер в обход лимита скорости).

### Как это работает

1. Устройство на Ubuntu/Debian (ноутбук, мини-ПК, Raspberry Pi) подключается к основному роутеру со статическим IP в локальной сети (например, `192.168.1.10`).
2. При запуске `enable-cake`:
   - На главном роутере отключается встроенный DHCP (для Huawei HiLink — автоматически через `huawei-dhcp-toggle.py`, для других роутеров — вручную в веб-интерфейсе).
   - На Linux-шлюзе запускается `dnsmasq` (`cake-dhcp.service`), который раздаёт обычным клиентам шлюз Linux-хоста, а устройствам с тегом `vip` — прямой шлюз роутера (`192.168.1.1`).
   - Входящий и исходящий трафик обычных клиентов проходит через очередь ядра Linux `sch_cake` с настраиваемой полосой (например, `20mbit`).
3. При запуске `restore-router` или выключении Linux-шлюза (`cake-failsafe-shutdown.service`) локальный DHCP и `tc qdisc` отключаются, а встроенный DHCP на роутере включается обратно.

### Стек

- Linux networking: `tc` (`sch_cake`), `iptables` (NAT), `iproute2`, `dnsmasq`, `systemd`
- Python 3 (стандартная библиотека: `AF_PACKET` raw sockets, `http.client`, `xml.etree`)
- Bash, PowerShell (опциональное управление с Windows-ПК)

### Структура проекта

- `install.sh` — установка зависимостей, скриптов, systemd-юнитов и базовой конфигурации `/etc/router-cake.env`.
- `router-cake.env.example` — шаблон переменных окружения для `/etc/router-cake.env`.
- `linux/bin/enable-cake` — включение CAKE и смена полосы на лету.
- `linux/bin/restore-router` — отключение шейпера и возврат DHCP на роутер.
- `linux/bin/cake-vip` — управление списком VIP-устройств (`/etc/dnsmasq-cake.d/whitelist.conf`).
- `linux/bin/cake-top` — текущая скорость по каждому клиенту в очереди CAKE.
- `linux/bin/cake-top-all` — общая сводка по всем устройствам, VIP и статистике LTE-модема Huawei.
- `linux/bin/cake-watch` — накопительный мониторинг трафика по устройствам и внешним сервисам (reverse DNS + ipinfo).
- `linux/sbin/cake-shaper.sh` — настройка форвардинга, NAT и очереди `sch_cake`.
- `linux/sbin/cake-dhcp-start.sh` — запуск `dnsmasq` с тегами `vip` / `!vip`.
- `linux/sbin/huawei-dhcp-toggle.py` — переключение DHCP на роутерах Huawei через HiLink XML API.
- `linux/systemd/` — юниты `cake-dhcp.service` и `cake-failsafe-shutdown.service`.
- `windows/enable-cake.ps1`, `windows/restore-router.ps1` — удалённое включение CAKE по SSH и аварийное восстановление роутера с Windows.

### Установка и настройка

1. Назначьте Linux-хосту статический IP в подсети роутера (например, `192.168.1.10`).
2. Запустите установщик (интерфейс, IP роутера и IP шлюза определяются автоматически или передаются аргументами):
   ```bash
   sudo ./install.sh
   # или явно:
   sudo ./install.sh eth0 192.168.1.1 192.168.1.10
   ```
3. Если используется роутер Huawei HiLink, укажите пароль администратора в `/etc/router-cake.env` (см. `router-cake.env.example`):
   ```ini
   ROUTER_IP=192.168.1.1
   ROUTER_USER=admin
   ROUTER_PASS=YOUR_ROUTER_PASSWORD
   ```
   Для роутеров других производителей отключите встроенный DHCP вручную в веб-панели.

### Использование

На Linux-шлюзе:

```bash
# Включить шейпер с лимитом 20 Мбит/с (или изменить полосу на лету)
enable-cake 20mbit

# Мониторинг трафика
cake-top
cake-top-all
cake-watch
cake-watch 192.168.1.105 --log

# Управление VIP-устройствами (прямой выход через роутер без лимита)
cake-vip
cake-vip add AA:BB:CC:DD:EE:FF WORKSTATION
cake-vip del AA:BB:CC:DD:EE:FF
cake-vip clear

# Отключить шейпер и вернуть DHCP на роутер
restore-router
```

Удалённо с Windows (параметры можно передавать аргументами или через `CAKE_GATEWAY_HOST`, `CAKE_SSH_USER`, `ROUTER_IP`, `ROUTER_USER`, `ROUTER_PASS`):

```powershell
.\windows\enable-cake.ps1 -Rate 20mbit -GatewayHost 192.168.1.10 -SshUser user
.\windows\restore-router.ps1 -GatewayHost 192.168.1.10 -SshUser user -RouterIp 192.168.1.1
```
