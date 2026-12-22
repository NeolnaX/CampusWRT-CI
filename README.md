# CampusWRT-CI

Clean-room, open-source, multi-architecture (**x86_64 VM + ARM64 Routers**) cloud-compiled OpenWrt/ImmortalWrt firmware project modeled on the [`VIKINGYFY/OpenWRT-CI`](https://github.com/VIKINGYFY/OpenWRT-CI) workflow paradigm.

## Highlights

- **Cross-Architecture by Design (`x86_64` + `ARM64`)**:
  - Core orchestration package `campusguard` and modern client-side JS UI `luci-app-campusguard` are pure `PKGARCH:=all` (zero Lua bytecode, zero out-of-tree `.ko` modules).
  - Full-source CI builds ship `CONFIG_BPF_SYSCALL=y` (upstream kernel 6.18) + `kmod-sched-bpf` uniformly across `x86_64`, `MEDIATEK` (MT7981/MT7986/MT7987/MT7988, 65 profiles), `QUALCOMMAX` (IPQ60xx/IPQ807x), `QUALCOMMBE` (IPQ53xx/IPQ95xx), and `ROCKCHIP` (RK3328/RK3399/RK3568/RK3588: R2S/R4S/R5C/R5S/R6C/R6S), with [`maofan`](https://github.com/huladabang/luci-theme-maofan) (`luci-theme-maofan` + `luci-app-maofan` + `maofan-data` + `maofan-stun`) as the default LuCI theme.
- **Modern Rust + Aya eBPF TCX + `nftables` Anti-Detection Stack**:
  - **L3/L7 Rewriting & DPI Desync (`NeolnaX/ua2f-rs` — UARF)**: Zero-proxy Rust multi-core NFQUEUE streaming HTTP DFA (`uarf-core`, ~2–3 MiB RSS) + Aya eBPF TCX kernel fast-path (`uarf-ebpf`) with native `--preserve-mark-mask 0xf0000000` dual-WAN policy-routing mark preservation across both conntrack and raw DPI-Desync sockets (`RawInjector`) for IPID=0 (RFC 6864 DF=1 safe), TCP SYN Timestamp stripping, TCP SYN Window normalization, equal-length `'F'` or custom-template in-place UA rewriting, and DPI Desync (first-packet TCP split reorder + low-TTL bad-checksum fake injection).
  - **Dual-Terminal Mode (`dual_split`)**: Early `nftables` `PREROUTING` 4-tier classification (manual per-client override -> OS domain `nftset` pinning -> native `dnsmasq` DHCP Option 60 / Hostname / Option 55 classifier so macOS/Linux TTL=64 laptops accurately route via PC WAN even under Apple Private Wi-Fi Address -> TTL `<=64` Mobile vs `>64` PC fallback) with egress-device-bound (`oifname`) UARF queue dispatch so `fallback` failover never leaks Mobile UA onto Windows WAN1.
  - **Per-Client Governance (`clients.js` + `arpbind` + `eqos`)**: Live LAN client inventory with one-click PC/Mobile exit override, one-click WAN ban (`@banned_ips`/`@banned_macs`), `nftables` per-IP KB/s caps, `luci-app-eqos` (`tc htb + ifb`, patched for `clsact`/eBPF coexistence on `br-lan`), and `luci-app-arpbind` permanent ARP bindings.
  - **One-Click Diagnostics & Quick Wizard (`campus-diag` + `diag.js`)**: 3-step beginner setup wizard plus 7-subsystem full-chain diagnostics with one-click repair actions (`renew_wan`, `restart_campusguard`, `restart_campusauth`, `auto_ifdown`, `auto_ifup`).
  - **WAN Topology Adapter & ARM64 WISP**: Automatically uses dual independent vNICs on x86 VMs or persistent-MAC `macvlan` on single-WAN ARM routers, plus `luci-app-travelmate` on ARM64 Wi-Fi profiles (`MEDIATEK-WIFI-YES`, `QUALCOMMAX-WIFI-YES`).
  - **Native DHCP Fingerprint Spoofing**: Windows (`MSFT 5.0` / `LAPTOP-*` / Win Option 55) & Android (`android-dhcp-16` / `Xiaomi-15` / Android Option 55) using stock OpenWrt `netifd` UCI options (no `dhcp.sh` patching).
  - **Protocol Leak Guards & CERNET2 Native IPv6 Disguise**: DNS hijack (`udp/53`), TCP/53 & DoT/853 reject, HttpDNS/public DoH direct-IP block (IPv4 + IPv6), PCDN & telemetry blocklists, optional WebRTC STUN block, `filter_aaaa`, DoH (`https-dns-proxy` with school DHCP DNS passthrough), NTP hijack (`udp/123` + local `sysntpd`), QUIC (`udp/443`) block, IPv6 leak guard + optional **CERNET2 Native IPv6 Single-Terminal NAT66 & Hop Limit/DSCP normalization**, OS-matched NCSI connectivity probes, and selective HW/SW Flow Offloading with zero-variance TTL alignment.
  - **Unified CampusAuth Suite (`Packages/campusauth/`, `PKGARCH:=all` + native C plugins)**:
    - **Ruijie / H3C 802.1X**: `mentohust` (with dual-config primary+secondary cascade & `renewip` DHCP renewal) + `minieap` (Ruijie V3/V4 & H3C).
    - **Dr.COM**: `dogcom` (DHCP & PPPoE modes with online `dogcom.conf` editor).
    - **AnLang / AnTeng BAS**: `atclient` (UDP 3848/3850 heartbeat & auth).
    - **China Telecom ESurfing (`adial_yn` / `hubei_web` + Guangdong `ESurfingClient-CVersion`)**: Clean-room WISPr XML Portal engine (`hubei_mac` `!^Mswx0`, `hubei_android` `!^Adcm0`, `yunnan_web` `!^B6EA`, `yunnan_pppoe`, `yunnan_dhcp_pppoe` with `campus-switch-dhcp`/`campus-switch-pppoe`, `generic_wispr`) plus [`BadGhost520/ESurfingClient-CVersion`](https://github.com/BadGhost520/ESurfingClient-CVersion) (`esurfingclient` + `luci-app-esurfingclient`) for Guangdong China Telecom encrypted campus dialer (multi-account & time windows).
    - **NetKeeper / ShanXun / YiXun (`campus-netkeeper`)**: Native `pppd 2.5+` plugin (`campus_netkeeper.so`, PAP + CHAP + `0600` passfile) + `campus-nk-pin` CLI + `netifd` `netkeeper` protocol covering 15 provincial PIN algorithms (incl. Hainan hex mode) & automatic WAN protocol restoration.
    - **Pluggable WebLogin Engine & Native Srun 4K**: 8 built-in campus portal presets (**Srun 4000/4K `{SRBX1}`** via native C `campus-srun-sign` XXTEA/HMAC-MD5/SHA1, Ruijie ePortal with URL-encoded `queryString`, Dr.COM Web, Srun 3K, WISPr, generic POST/GET) + custom shell script hook + RFC 3986 URL-encoded `{{USER}}`/`{{PASS}}`/`{{QUERY_ENC}}` template expansion.
    - **PortalRelay**: Timed per-client `nftables` bypass or temporary full-LAN pause for captive-portal login with automatic CampusGuard restoration.
    - **Ops & PPPoE Tools (`ops.js`)**: Cron-managed scheduled disconnect/reconnect (`campus-auto-ifdown` / `campus-auto-ifup`), unified multi-protocol outer-network Watchdog, and LuCI-managed `rp-pppoe-server`, `rp-pppoe-relay`, `ppp-mod-pptp`, `xl2tpd`.
  - **Network & Ops**: [`NeolnaX/campus-qos`](https://github.com/NeolnaX/campus-qos) (per-packet Rust + Aya eBPF clsact (SchedClassifier) QoS & Gaming Fast-Lane coexisting on `br-lan` via `clsact`), [`NeolnaX/campus-mwan`](https://github.com/NeolnaX/campus-mwan) (Rust + Aya eBPF Multi-WAN & Single-Line Multi-Dial), `luci-app-arpbind`, `luci-app-nlbwmon`, `luci-app-upnp`, `luci-app-autoreboot`, and live `campusguard-verify` WAN verifier.
- **Security Hardened**: Strict `wan -> lan` REJECT, `syn_flood=1`, SSH & Failsafe preserved, runtime state strictly in `/tmp` (zero ARM Flash wear).

## Repository Layout

- `.github/workflows/`: `Auto-Clean.yml` (daily 04:00 CST trigger + run housekeeper), `Cache-Clean.yml` (weekly Mon 03:30 CST cache prune), `X86-BUILD.yml` (with automated KVM E2E verification), `MTK-ALL.yml` (`MEDIATEK-WIFI-YES`/`NO`), `QCA-ALL.yml` (`IPQ60XX`/`IPQ807X`), `QCB-ALL.yml` (`IPQ53XX`/`IPQ95XX`), `ROCKCHIP-ALL.yml` (`R2S`/`R4S`/`R5C`/`R5S`/`R6C`/`R6S`), `ARM-ALL.yml` (manual single-target), reusable `WRT-CORE.yml` (with zero-downtime per-target release rollover)
- `Config/`: `GENERAL.txt`, `X86.txt`, `MEDIATEK-WIFI-YES.txt`, `MEDIATEK-WIFI-NO.txt`, `IPQ60XX-WIFI-YES.txt`, `IPQ60XX-WIFI-NO.txt`, `IPQ807X-WIFI-YES.txt`, `IPQ807X-WIFI-NO.txt`, `IPQ53XX.txt`, `IPQ95XX.txt`, `ROCKCHIP.txt`
- `Scripts/`: `Packages.sh`, `Handles.sh`, `Settings.sh`, `local-build.sh`, `test-x86-vm.sh` (43-assertion KVM E2E suite)
- `Packages/campusguard/`: `campusguard` + `luci-app-campusguard`
- `Packages/campusauth/`: `campusauth` + `luci-app-campusauth` + `campus-netkeeper`

## Local / Build-Server Quickstart

```bash
# Build x86_64 VM firmware (.img.gz + .qcow2 + .vmdk)
WRT_CONFIG=X86 ./Scripts/local-build.sh

# Build ARM64 MediaTek Filogic firmware (includes Wi-Fi + travelmate WISP)
WRT_CONFIG=MEDIATEK-WIFI-YES ./Scripts/local-build.sh

# Run end-to-end QEMU/KVM automated verification suite (43 assertions, requires root/KVM)
sudo ./Scripts/test-x86-vm.sh ./dist/X86/*squashfs-combined*.img.gz
```
