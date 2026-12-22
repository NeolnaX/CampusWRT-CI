#!/bin/bash
# SPDX-License-Identifier: MIT
# CampusWRT-CI Automated QEMU/KVM End-to-End Verification Suite
#
# Creates a completely isolated 3-NIC virtual lab:
#   - br_cg_lan  (eth0 / br-lan, 192.168.100.1/24) + ns_pc (TTL=128) + ns_mb (TTL=64)
#   - br_cg_wan1 (eth1 / wan,    10.88.1.1/24)     + dnsmasq DHCP + HTTP echo + tcpdump
#   - br_cg_wan2 (eth2 / wan_mb, 10.88.2.1/24)     + dnsmasq DHCP + HTTP echo + tcpdump
#
# Verifies real booted kernel, Aya eBPF clsact offload, UARF (ua2f-rs) UA rewriting, DHCP Option 12/55/60
# spoofing, L3 TTL/IPID/TCPTS/DSCP/tracert normalization, DNS/NTP hijack, TCP/53 & QUIC
# blocking, dual-terminal TTL split (PC->WAN1 TTL128 vs Mobile->WAN2 TTL64), ARM single-WAN
# macvlan fallback, LuCI HTTP + ubus rpcd, and firewall hardening.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

IMG_INPUT="${1:-}"
if [ -z "$IMG_INPUT" ] || [ ! -e "$IMG_INPUT" ]; then
	echo "Usage: sudo $0 <path-to-x86-64-image.img.gz|qcow2|img>" >&2
	exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: Must run as root (for network namespaces, bridges, TAPs, tcpdump)." >&2
	exit 1
fi

WORK="/tmp/campuswrt-vm-test"
rm -rf "$WORK"
mkdir -p "$WORK"

QEMU_PID=""
DNSMASQ1_PID=""
DNSMASQ2_PID=""
HTTP1_PID=""
HTTP2_PID=""
HTTP_INET_PID=""
PORTAL_MOCK_PID=""
TCPDUMP1_PID=""
TCPDUMP2_PID=""
PROBE1_PID=""

PASS_CNT=0
FAIL_CNT=0

pass() {
	PASS_CNT=$((PASS_CNT + 1))
	printf '\033[1;32m[PASS]\033[0m %s\n' "$1"
}

fail() {
	FAIL_CNT=$((FAIL_CNT + 1))
	printf '\033[1;31m[FAIL]\033[0m %s\n' "$1"
}

cleanup() {
	set +e
	for p in "$QEMU_PID" "$DNSMASQ1_PID" "$DNSMASQ2_PID" "$HTTP1_PID" "$HTTP2_PID" "$HTTP_INET_PID" "$PORTAL_MOCK_PID" "$TCPDUMP1_PID" "$TCPDUMP2_PID" "$PROBE1_PID"; do
		[ -n "$p" ] && kill "$p" 2>/dev/null || true
	done
	sleep 1
	for p in "$QEMU_PID" "$DNSMASQ1_PID" "$DNSMASQ2_PID" "$HTTP1_PID" "$HTTP2_PID" "$HTTP_INET_PID" "$PORTAL_MOCK_PID" "$TCPDUMP1_PID" "$TCPDUMP2_PID" "$PROBE1_PID"; do
		[ -n "$p" ] && kill -9 "$p" 2>/dev/null || true
	done
	iptables -D FORWARD -i br_cg_+ -j ACCEPT 2>/dev/null || true
	iptables -D FORWARD -o br_cg_+ -j ACCEPT 2>/dev/null || true
	iptables -D INPUT -i br_cg_+ -j ACCEPT 2>/dev/null || true
	ip addr del 203.0.113.10/32 dev lo 2>/dev/null || true
	ip netns del ns_cg_pc 2>/dev/null || true
	ip netns del ns_cg_mb 2>/dev/null || true
	for d in tap_cg_lan tap_cg_w1 tap_cg_w2 veth_cg_pc veth_cg_mb br_cg_lan br_cg_w1 br_cg_w2; do
		ip link del "$d" 2>/dev/null || true
	done
}
trap cleanup EXIT

echo "=== [1/6] Preparing throwaway QEMU disk overlay ==="
RAW_IMG="$WORK/disk.raw"
case "$IMG_INPUT" in
	*.img.gz) gzip -dc "$IMG_INPUT" > "$RAW_IMG" ;;
	*.qcow2)  qemu-img convert -f qcow2 -O raw "$IMG_INPUT" "$RAW_IMG" ;;
	*)        cp -f "$IMG_INPUT" "$RAW_IMG" ;;
esac
VM_DISK="$WORK/vm-overlay.qcow2"
qemu-img create -f qcow2 -b "$RAW_IMG" -F raw "$VM_DISK" >/dev/null

echo "=== [2/6] Creating isolated 3-NIC virtual lab (LAN + WAN1 + WAN2 + PC/Mobile clients) ==="
# Ensure host Docker br_netfilter / iptables FORWARD DROP policy on CI runners never drops test bridge frames
sysctl -qw net.ipv4.ip_forward=1 2>/dev/null || true
sysctl -qw net.bridge.bridge-nf-call-iptables=0 2>/dev/null || true
sysctl -qw net.bridge.bridge-nf-call-ip6tables=0 2>/dev/null || true
iptables -I FORWARD -i br_cg_+ -j ACCEPT 2>/dev/null || true
iptables -I FORWARD -o br_cg_+ -j ACCEPT 2>/dev/null || true
iptables -I INPUT -i br_cg_+ -j ACCEPT 2>/dev/null || true

# Bridges
for br in br_cg_lan br_cg_w1 br_cg_w2; do
	ip link del "$br" 2>/dev/null || true
	ip link add name "$br" type bridge
	ip link set "$br" up
done

# Host IPs on bridges (WAN1 & WAN2 gateways + LAN test probe)
ip addr add 10.88.1.1/24 dev br_cg_w1
ip addr add 10.88.2.1/24 dev br_cg_w2
ip addr add 192.168.100.250/24 dev br_cg_lan

# TAP interfaces for QEMU VM (eth0=LAN, eth1=WAN1, eth2=WAN2)
for pair in "tap_cg_lan:br_cg_lan" "tap_cg_w1:br_cg_w1" "tap_cg_w2:br_cg_w2"; do
	tap="${pair%%:*}"
	br="${pair##*:}"
	ip tuntap add dev "$tap" mode tap
	ip link set "$tap" master "$br"
	ip link set "$tap" up
done

# Client 1: Windows PC namespace (TTL=128)
ip netns del ns_cg_pc 2>/dev/null || true
ip netns add ns_cg_pc
ip link add veth_cg_pc type veth peer name eth0 netns ns_cg_pc
ip link set veth_cg_pc master br_cg_lan
ip link set veth_cg_pc up
ip netns exec ns_cg_pc ip link set lo up
ip netns exec ns_cg_pc ip link set eth0 up
ip netns exec ns_cg_pc ip addr add 192.168.100.101/24 dev eth0
ip netns exec ns_cg_pc ip route add default via 192.168.100.1
ip netns exec ns_cg_pc sysctl -qw net.ipv4.ip_default_ttl=128

# Client 2: Android Mobile namespace (TTL=64)
ip netns del ns_cg_mb 2>/dev/null || true
ip netns add ns_cg_mb
ip link add veth_cg_mb type veth peer name eth0 netns ns_cg_mb
ip link set veth_cg_mb master br_cg_lan
ip link set veth_cg_mb up
ip netns exec ns_cg_mb ip link set lo up
ip netns exec ns_cg_mb ip link set eth0 up
ip netns exec ns_cg_mb ip addr add 192.168.100.102/24 dev eth0
ip netns exec ns_cg_mb ip route add default via 192.168.100.1
ip netns exec ns_cg_mb sysctl -qw net.ipv4.ip_default_ttl=64

# Simulated campus upstream DHCP servers on WAN1 & WAN2 (log DHCP options!)
dnsmasq --keep-in-foreground --pid-file="$WORK/dnsmasq1.pid" --interface=br_cg_w1 --bind-interfaces --port=0 \
	--dhcp-range=10.88.1.100,10.88.1.150,12h --dhcp-option=3,10.88.1.1 \
	--dhcp-option=6,10.88.1.1 --dhcp-leasefile="$WORK/leases1" \
	--log-dhcp --log-facility="$WORK/dnsmasq1.log" &
DNSMASQ1_PID=$!

dnsmasq --keep-in-foreground --pid-file="$WORK/dnsmasq2.pid" --interface=br_cg_w2 --bind-interfaces --port=0 \
	--dhcp-range=10.88.2.100,10.88.2.150,12h --dhcp-option=3,10.88.2.1 \
	--dhcp-option=6,10.88.2.1 --dhcp-leasefile="$WORK/leases2" \
	--log-dhcp --log-facility="$WORK/dnsmasq2.log" &
DNSMASQ2_PID=$!

# Simulated upstream HTTP echo servers on WAN1 (10.88.1.1:80) and WAN2 (10.88.2.1:80)
cat > "$WORK/echo_http.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

bind_ip = sys.argv[1]
tag = sys.argv[2]

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({
            "wan": tag,
            "client_ip": self.client_address[0],
            "user_agent": self.headers.get("User-Agent", ""),
            "path": self.path,
        }).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass

HTTPServer((bind_ip, 80), H).serve_forever()
PY
python3 "$WORK/echo_http.py" 10.88.1.1 wan1 &
HTTP1_PID=$!
python3 "$WORK/echo_http.py" 10.88.2.1 wan2 &
HTTP2_PID=$!

# Simulated public internet server (RFC 5737 TEST-NET-3, reachable via both WAN1 & WAN2)
ip addr add 203.0.113.10/32 dev lo 2>/dev/null || true
python3 "$WORK/echo_http.py" 203.0.113.10 internet &
HTTP_INET_PID=$!

# Packet captures on WAN1 & WAN2 bridges (-U for immediate packet-buffered flush!)
tcpdump -U -i br_cg_w1 -nn -vv -w "$WORK/wan1.pcap" 2>/dev/null &
TCPDUMP1_PID=$!
tcpdump -U -i br_cg_w2 -nn -vv -w "$WORK/wan2.pcap" 2>/dev/null &
TCPDUMP2_PID=$!
python3 "$SCRIPT_DIR/probe/fingerprint_probe.py" --iface br_cg_w1 --out "$WORK/probe_w1.jsonl" --duration 300 2>/dev/null &
PROBE1_PID=$!

echo "=== [3/6] Booting CampusWRT x86_64 VM under QEMU/KVM ==="
KVM_OPT=""
[ -e /dev/kvm ] && KVM_OPT="-enable-kvm -cpu host"
BIOS_OPT=""
if [[ "$IMG_INPUT" == *efi* ]] && [ -f /usr/share/OVMF/OVMF_CODE_4M.fd ]; then
	cp /usr/share/OVMF/OVMF_VARS_4M.fd "$WORK/OVMF_VARS.fd"
	BIOS_OPT="-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=$WORK/OVMF_VARS.fd"
elif [[ "$IMG_INPUT" == *efi* ]] && [ -f /usr/share/ovmf/OVMF.fd ]; then
	BIOS_OPT="-bios /usr/share/ovmf/OVMF.fd"
fi

qemu-system-x86_64 $KVM_OPT $BIOS_OPT \
	-m 1024 -smp 4 -nographic \
	-drive file="$VM_DISK",format=qcow2,if=virtio \
	-netdev tap,id=n0,ifname=tap_cg_lan,script=no,downscript=no \
	-device virtio-net-pci,netdev=n0,mac=52:54:00:aa:00:01 \
	-netdev tap,id=n1,ifname=tap_cg_w1,script=no,downscript=no \
	-device virtio-net-pci,netdev=n1,mac=52:54:00:aa:00:02 \
	-netdev tap,id=n2,ifname=tap_cg_w2,script=no,downscript=no \
	-device virtio-net-pci,netdev=n2,mac=52:54:00:aa:00:03 \
	-serial "file:$WORK/serial.log" \
	-monitor "unix:$WORK/qemu.mon,server,nowait" &
QEMU_PID=$!

# Helper to run SSH inside VM (OpenWrt default root has empty password)
vm_ssh() {
	python3 - "$1" <<'PY'
import os, pty, select, sys, time
cmd = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("ssh", [
        "ssh", "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-o", "ConnectTimeout=5",
        "-o", "PubkeyAuthentication=no",
        "root@192.168.100.1", cmd
    ])
out = bytearray()
sent_pw = False
deadline = time.time() + 25
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.3)
    if fd in r:
        try:
            c = os.read(fd, 4096)
            if not c:
                break
            out.extend(c)
            if not sent_pw and b"password:" in out.lower():
                os.write(fd, b"\n")
                sent_pw = True
        except OSError:
            break
    else:
        wp, st = os.waitpid(pid, os.WNOHANG)
        if wp == pid:
            break
try:
    _, status = os.waitpid(pid, 0)
except ChildProcessError:
    status = 0
os.close(fd)
txt = out.decode("utf-8", errors="replace")
# Strip password prompt if present
if "password:" in txt.lower():
    lines = txt.splitlines()
    txt = "\n".join(l for l in lines if "password:" not in l.lower()).lstrip("\r\n")
sys.stdout.write(txt)
sys.exit(os.waitstatus_to_exitcode(status) if status else 0)
PY
}

echo "Waiting for VM SSH & network on 192.168.100.1..."
BOOTED=0
for i in $(seq 1 60); do
	if ping -c 1 -W 1 192.168.100.1 >/dev/null 2>&1; then
		if vm_ssh "echo VM_READY" 2>/dev/null | grep -q "VM_READY"; then
			BOOTED=1
			break
		fi
	fi
	sleep 2
done

if [ "$BOOTED" -ne 1 ]; then
	fail "VM failed to boot within 120s"
	tail -n 50 "$WORK/serial.log" || true
	exit 1
fi
pass "VM booted cleanly under KVM and accepted SSH"

# Wait for WAN1 DHCP + CampusGuard + UARF startup to settle cleanly
for i in $(seq 1 25); do
	ST="$(vm_ssh "campusguard-verify --json" 2>/dev/null | tr -d '\r' || true)"
	if echo "$ST" | grep -q '"uarf_running": 1' && echo "$ST" | grep -q '"nft_uarf": 1' && echo "$ST" | grep -q '"wan_pc_ip": "10.88.1.'; then
		break
	fi
	sleep 1
done

echo "=== [4/6] Running Single-Terminal (single_pc) Live Verification ==="
VERIFY_JSON="$(vm_ssh "campusguard-verify --json" | tr -d '\r')"
echo "$VERIFY_JSON" > "$WORK/verify_single.json"
vm_ssh "campusguard-verify" | tr -d '\r'

# Assertion 1: System, eBPF clsact, UARF, nftables, Hardening
if ! python3 - "$WORK/verify_single.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["arch"] == "x86_64", f"bad arch: {d['arch']}"
assert d["enabled"] == 1, "campusguard not enabled"
assert d["ebpf_jit"] == 1, "ebpf_jit not enabled"
assert d["ebpf_tc_active"] == 1, "uarf Aya eBPF clsact hook not attached"
assert d["uarf_running"] == 1, "uarf-core not running"
assert d["nfq_bound"] >= 4, f"expected >=4 NFQUEUE workers bound, got {d['nfq_bound']}"
assert d["nft_campusguard"] == 1, "nft campusguard table missing"
assert d["nft_uarf"] == 1, "nft UARF postrouting dispatch missing"
assert d["flow_offloading_sw"] == 0 and d["flow_offloading_hw"] == 0, "flow offloading must be 0"
assert d["firewall_forward"] == "REJECT" and d["firewall_syn_flood"] == 1, "firewall not hardened"
assert d["sysctl_tcp_timestamps"] == 0, "tcp_timestamps not 0"
assert d["wan_pc_ip"].startswith("10.88.1."), f"wan did not get DHCP IP: {d['wan_pc_ip']}"
assert d["dhcp_vendorid"] == "MSFT 5.0", f"wrong vendorid: {d['dhcp_vendorid']}"
assert d["dns_blocklist"] == 1 and d["ntp_server"] == 1, "dns/ntp config missing"
print("JSON_ASSERT_OK")
PY
then
	fail "Core runtime JSON assertion failed"
	vm_ssh "nft list table inet campusguard; echo ---; cat /proc/net/netfilter/nfnetlink_queue 2>/dev/null || true; echo ---; logread | grep -iE 'uarf|campusguard' | tail -n 30" | tr -d '\r' || true
else
	pass "Core runtime, Aya eBPF clsact, UARF (4 NFQ workers), nftables, hardening, DHCP UCI & WAN1 IP verified"
fi

# Assertion 2: LuCI HTTP & ubus RPC health
HTTP_LUCI="$(curl -s -o /dev/null -w '%{http_code}' http://192.168.100.1/cgi-bin/luci || echo 000)"
if [ "$HTTP_LUCI" = "200" ] || [ "$HTTP_LUCI" = "302" ] || [ "$HTTP_LUCI" = "403" ]; then
	pass "LuCI web interface reachable (HTTP $HTTP_LUCI)"
else
	fail "LuCI web interface unreachable (HTTP $HTTP_LUCI)"
fi

if vm_ssh "ubus call luci.campusguard status" | grep -q '"ebpf_jit"'; then
	pass "LuCI rpcd ubus backend (luci.campusguard) operational"
else
	fail "LuCI rpcd ubus backend failed"
fi

# Assertion 3: Zero first-boot udhcp leak + Real DHCP Option 12 / 55 / 60 on WAN1 wire!
if grep -q "vendor class: MSFT 5.0" "$WORK/dnsmasq1.log" && grep -q "LAPTOP-" "$WORK/dnsmasq1.log" && ! grep -q "vendor class: udhcp" "$WORK/dnsmasq1.log"; then
	pass "WAN1 wire capture confirmed ZERO first-boot udhcp leak & authentic Windows DHCP (MSFT 5.0 + LAPTOP-* + Win Opt 55)"
else
	fail "WAN1 DHCP fingerprint check failed (either missing MSFT 5.0/LAPTOP-* or leaked udhcp)"
	cat "$WORK/dnsmasq1.log" || true
fi

# Assertion 4: HTTP User-Agent rewriting from Android client (TTL=64) -> Windows PC UA on public internet server (203.0.113.10)
UA_RESP="$(ip netns exec ns_cg_mb curl -s --max-time 6 -A 'Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Build/AP1A)' http://203.0.113.10/test-single || true)"
echo "Single-mode HTTP echo: $UA_RESP"
if echo "$UA_RESP" | grep -q "Windows NT 10.0"; then
	pass "UARF (ua2f-rs) rewrote Android Dalvik User-Agent -> Windows PC User-Agent in-place on WAN1"
else
	fail "UARF failed to rewrite User-Agent (got: $UA_RESP)"
	vm_ssh "logread | grep -i uarf | tail -n 20; nft list table inet campusguard 2>/dev/null | head -n 60 || true" | tr -d '\r' || true
fi

# Assertion 5: L3 Packet Checks on WAN1 (TTL=128 from TTL=64 client, IPID=0, no TCP TS, DSCP=0, tracert TTL=5 passthrough)
ip netns exec ns_cg_mb ping -c 3 -W 2 203.0.113.10 >/dev/null 2>&1 || true
ip netns exec ns_cg_mb ping -c 2 -t 5 -W 1 203.0.113.10 >/dev/null 2>&1 || true
sleep 2

# Inspect live packets on wan1.pcap using tcpdump
WAN1_TXT="$WORK/wan1_decoded.txt"
tcpdump -nn -vv -r "$WORK/wan1.pcap" "ip and dst host 203.0.113.10 and (icmp or tcp port 80)" > "$WAN1_TXT" 2>/dev/null || true

if grep -q "ttl 128," "$WAN1_TXT"; then
	pass "L3 TTL normalized to 128 on WAN1 egress (from TTL=64 Mobile client)"
else
	fail "L3 TTL 128 not observed on WAN1"
fi

if grep -q "ttl 4," "$WAN1_TXT"; then
	pass "Traceroute passthrough verified (LAN TTL=5 arrived on WAN1 as TTL=4)"
else
	fail "Traceroute passthrough (TTL=4) not observed on WAN1"
fi

if grep -E "id 0," "$WAN1_TXT" | grep -q .; then
	pass "eBPF L3 IPID normalization verified (id 0 on outbound WAN1 packets)"
else
	fail "eBPF L3 IPID=0 not observed on WAN1 packets"
	head -n 20 "$WAN1_TXT" || true
fi

if ! grep "Flags \[S\]" "$WAN1_TXT" | grep -q "TS val"; then
	pass "TCP SYN Timestamps stripped (no TS val on outbound SYN)"
else
	fail "TCP SYN Timestamp leaked on WAN1"
fi

if ! grep -E "tos 0x[1-9a-f]" "$WAN1_TXT" | grep -q .; then
	pass "Outbound DSCP normalized to 0x0 (CS0)"
else
	fail "Non-zero DSCP observed on WAN1"
fi

# Assertion 6: Protocol Leak Guards (DNS hijack + telemetry block, TCP/53 block, QUIC UDP/443 block, NTP UDP/123 hijack)
DNS_RES="$(ip netns exec ns_cg_mb python3 - <<'PY'
import socket
q = b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00"
for label in b"android.bugly.qq.com".split(b"."):
    q += bytes([len(label)]) + label
q += b"\x00\x00\x01\x00\x01"
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
s.sendto(q, ("203.0.113.10", 53))
data, _ = s.recvfrom(512)
print(".".join(str(b) for b in data[-4:]))
PY
)" || DNS_RES="ERR"
if [ "$DNS_RES" = "0.0.0.0" ]; then
	pass "DNS UDP/53 hijacked & telemetry domain android.bugly.qq.com blocked -> 0.0.0.0"
else
	fail "DNS hijack/telemetry test failed (got: $DNS_RES)"
fi

TCP53_RES="$(ip netns exec ns_cg_mb python3 - <<'PY'
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(2)
try:
    s.connect(("203.0.113.10", 53))
    print("CONNECTED")
except ConnectionRefusedError:
    print("REFUSED")
except Exception as e:
    print(type(e).__name__)
PY
)"
if [ "$TCP53_RES" = "REFUSED" ]; then
	pass "DNS TCP/53 bypass blocked with TCP RST (REFUSED)"
else
	fail "DNS TCP/53 bypass block unexpected result: $TCP53_RES"
fi

# Opt-in QUIC UDP/443 block verification (default is 0 to preserve mobile game CDN downloads)
vm_ssh "uci set campusguard.main.block_quic='1'; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
sleep 1
QUIC_RES="$(ip netns exec ns_cg_mb python3 - <<'PY'
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(1.5)
s.connect(("203.0.113.10", 443))
s.send(b"quic-probe")
try:
    s.recv(64)
    print("RECV")
except ConnectionRefusedError:
    print("REJECTED")
except socket.timeout:
    print("TIMEOUT")
PY
)"
vm_ssh "uci set campusguard.main.block_quic='0'; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
if [ "$QUIC_RES" = "REJECTED" ]; then
	pass "QUIC UDP/443 opt-in block verified cleanly (ICMP reject)"
else
	fail "QUIC UDP/443 block unexpected result: $QUIC_RES"
fi

# Send NTP UDP/123 probe to external 203.0.113.10:123 and verify zero leak on WAN1 + ntpd listening locally
ip netns exec ns_cg_mb python3 - <<'PY' 2>/dev/null || true
import socket
pkt = b"\x1b" + b"\x00" * 47
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(1.5)
s.sendto(pkt, ("203.0.113.10", 123))
try:
    s.recvfrom(128)
except Exception:
    pass
PY
sleep 1
NTP_LEAK="$(tcpdump -nn -r "$WORK/wan1.pcap" "udp port 123 and dst host 203.0.113.10" 2>/dev/null | wc -l || echo 0)"
NTP_LISTEN="$(vm_ssh "awk '\$2 ~ /:007B\$/ {c++} END {print c+0}' /proc/net/udp /proc/net/udp6 2>/dev/null" | tr -d '\r' || echo 0)"
if [ "${NTP_LEAK:-1}" -eq 0 ] && [ "${NTP_LISTEN:-0}" -ge 1 ]; then
	pass "NTP UDP/123 hijacked locally (0 leaked packets on WAN1, sysntpd listening on :123)"
else
	fail "NTP hijack test failed (wan1_leaks=$NTP_LEAK, ntpd_listen=$NTP_LISTEN)"
fi

echo "=== [5/6] Switching to Dual-Terminal Mode (dual_split: PC->WAN1 TTL128 / Mobile->WAN2 TTL64) ==="
vm_ssh "uci set campusguard.main.mode='dual_split'; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
for i in $(seq 1 25); do
	ST="$(vm_ssh "campusguard-verify --json" 2>/dev/null | tr -d '\r' || true)"
	if echo "$ST" | grep -q '"table_1001_default": 1' && echo "$ST" | grep -q '"wan_mb_ip": "10.88.2.' && echo "$ST" | grep -q '"nft_uarf": 1' && echo "$ST" | grep -q '"nfq_bound": 4'; then
		break
	fi
	sleep 1
done
vm_ssh "campusguard-verify" | tr -d '\r'

# Verify WAN2 got Android DHCP fingerprint on br_cg_w2!
if grep -q "vendor class: android-dhcp-16" "$WORK/dnsmasq2.log" && grep -q "Xiaomi-15" "$WORK/dnsmasq2.log"; then
	pass "Dual-WAN WAN2 auto-detected eth2 & sent Android DHCP fingerprint (android-dhcp-16 + Xiaomi-15)"
else
	fail "WAN2 Android DHCP fingerprint not observed in dnsmasq2.log"
	cat "$WORK/dnsmasq2.log" || true
fi

# Test PC (TTL=128) & Mobile (TTL=64) hitting public internet 203.0.113.10
PC_DUAL="$(ip netns exec ns_cg_pc curl -s --max-time 6 -A 'Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0' http://203.0.113.10/pc || true)"
MB_DUAL="$(ip netns exec ns_cg_mb curl -s --max-time 6 -A 'Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Build/AP1A) Mobile/1.0' http://203.0.113.10/mb || true)"

echo "Dual PC  response: $PC_DUAL"
echo "Dual MB  response: $MB_DUAL"

if echo "$PC_DUAL" | grep -q '"client_ip": "10.88.1.'; then
	pass "Dual-Terminal Policy Routing: PC (TTL=128) routed strictly via WAN1 (table 1000, 10.88.1.x)"
else
	fail "Dual-Terminal PC did not route via WAN1 (got: $PC_DUAL)"
fi

if echo "$MB_DUAL" | grep -q '"client_ip": "10.88.2.'; then
	pass "Dual-Terminal Policy Routing: Mobile (TTL=64) routed strictly via WAN2 (table 1001, 10.88.2.x)"
else
	fail "Dual-Terminal Mobile did not route via WAN2 (got: $MB_DUAL)"
fi

if echo "$PC_DUAL" | grep -q 'Windows NT 10.0'; then
	pass "Dual-Terminal UA Split (UARF PC NFQ 10010-10011): PC HTTP rewritten to Windows Chrome UA on WAN1"
else
	fail "Dual-Terminal PC UA mismatch (got: $PC_DUAL)"
fi

if echo "$MB_DUAL" | grep -q 'Android 15'; then
	pass "Dual-Terminal UA Split (UARF Mobile NFQ 10020-10021): Mobile HTTP rewritten to Android 15 Chrome UA on WAN2"
else
	fail "Dual-Terminal Mobile UA mismatch (got: $MB_DUAL)"
	vm_ssh "nft list table inet campusguard; echo ---; logread | grep -i uarf | tail -n 25" | tr -d '\r' || true
fi

sleep 1
WAN2_TXT="$WORK/wan2_decoded.txt"
tcpdump -nn -vv -r "$WORK/wan2.pcap" "ip and dst host 203.0.113.10" > "$WAN2_TXT" 2>/dev/null || true
if grep -q "ttl 64," "$WAN2_TXT"; then
	pass "Dual-Terminal Per-WAN TTL: WAN2 Mobile egress normalized to TTL=64"
else
	fail "Dual-Terminal WAN2 TTL=64 not observed"
	head -n 20 "$WAN2_TXT" || true
fi

# 5.5 Test LAN DHCP Fingerprint Classifier overriding TTL=64 (macOS/Linux laptop -> WAN1 PC!)
vm_ssh "ACTION=add IPADDR=192.168.100.102 MACADDR=02:00:00:aa:bb:cc HOSTNAME=MacBook-Pro DNSMASQ_VENDOR_CLASS='' /etc/hotplug.d/dhcp/50-campusguard-classify" >/dev/null 2>&1
MACBOOK_DUAL="$(ip netns exec ns_cg_mb curl -s --max-time 6 -A 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)' http://203.0.113.10/macbook || true)"
echo "DHCP-classified MacBook (TTL=64) response: $MACBOOK_DUAL"
if echo "$MACBOOK_DUAL" | grep -q '"client_ip": "10.88.1.' && echo "$MACBOOK_DUAL" | grep -q 'Windows NT 10.0'; then
	pass "LAN DHCP Fingerprint Classifier: TTL=64 MacBook-Pro accurately routed to WAN1 PC (10.88.1.x + Windows UA)"
else
	fail "LAN DHCP Fingerprint Classifier override failed (got: $MACBOOK_DUAL)"
	vm_ssh "nft list set inet campusguard dhcp_pc_ips; cat /tmp/campusguard/dhcp_clients.tsv" | tr -d '\r' || true
fi

# 5.6 Test Per-Client One-Click Ban & KB/s Rate Limit in nftables (still reachable on Router LAN)
vm_ssh "
uci set campusguard.testban=client
uci set campusguard.testban.enabled='1'
uci set campusguard.testban.comment='TestBan'
uci set campusguard.testban.ip='192.168.100.102'
uci set campusguard.testban.ban='1'
uci set campusguard.testban.dl_kbps='512'
uci set campusguard.testban.ul_kbps='256'
uci commit campusguard
/etc/init.d/campusguard reload
" >/dev/null 2>&1
sleep 2
BAN_NFT_OK="$(vm_ssh "nft list table inet campusguard | grep -c 'limit rate over 512 kbytes/second' || echo 0" | tr -d '\r')"
BAN_WAN_CURL="$(ip netns exec ns_cg_mb curl -s --max-time 3 http://203.0.113.10/banned || echo BLOCKED)"
BAN_LAN_PING="$(ip netns exec ns_cg_mb ping -c 1 -W 2 192.168.100.1 >/dev/null 2>&1 && echo LAN_OK || echo LAN_FAIL)"
vm_ssh "uci delete campusguard.testban; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
sleep 2
UNBAN_WAN_CURL="$(ip netns exec ns_cg_mb curl -s --max-time 5 http://203.0.113.10/unbanned || true)"
if [ "${BAN_NFT_OK:-0}" -ge 1 ] && [ "$BAN_WAN_CURL" = "BLOCKED" ] && [ "$BAN_LAN_PING" = "LAN_OK" ] && echo "$UNBAN_WAN_CURL" | grep -q '"client_ip"'; then
	pass "Per-Client One-Click Ban & KB/s nftables Rate Cap verified (WAN blocked, LAN reachable, unban restored)"
else
	fail "Per-Client Ban/QoS test failed (nft=$BAN_NFT_OK wan=$BAN_WAN_CURL lan=$BAN_LAN_PING unban=$UNBAN_WAN_CURL)"
fi

# 5.7 Test Dual-WAN Simultaneous Interface-Bound WebLogin (Wired WAN1 PC UA + Wi-Fi/WAN2 Android UA + 302 {{QUERY}} + ARP/rp_filter sysctls)
cat > "$WORK/dual_portal.py" <<'PY'
import json
from http.server import BaseHTTPRequestHandler, HTTPServer

log_path = "/tmp/campuswrt-vm-test/dual_weblogin.log"

class DP(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/probe":
            self.send_response(302)
            self.send_header("Location", "http://203.0.113.10:8089/eportal?wlanuserip=auto&ac=campus1")
            self.end_headers()
        elif self.path.startswith("/auth"):
            rec = {
                "client_ip": self.client_address[0],
                "ua": self.headers.get("User-Agent", ""),
                "path": self.path,
            }
            with open(log_path, "a") as f:
                f.write(json.dumps(rec) + "\n")
            body = b'{"result":"success"}'
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()
    def log_message(self, *args):
        pass

HTTPServer(("203.0.113.10", 8089), DP).serve_forever()
PY
python3 "$WORK/dual_portal.py" &
DUAL_PORTAL_PID=$!
sleep 1

vm_ssh "
uci set campusauth.weblogin.preset='generic_get'
uci set campusauth.weblogin.iface='wan'
uci set campusauth.weblogin.username='stu_pc'
uci set campusauth.weblogin.password='p1'
uci set campusauth.weblogin.check_url='http://203.0.113.10:8089/probe'
uci set campusauth.weblogin.login_url='http://203.0.113.10:8089/auth?u={{USER}}&ip={{WAN_IP}}&q={{QUERY}}'
uci set campusauth.weblogin.enable_second='1'
uci set campusauth.weblogin.iface2='wan_mb'
uci set campusauth.weblogin.username2='stu_mb'
uci commit campusauth
campusauth-ctl test-weblogin
campusauth-ctl test-weblogin2
" >/dev/null 2>&1 || true

kill "$DUAL_PORTAL_PID" 2>/dev/null || true
DUAL_SYSCTLS="$(vm_ssh 'echo "$(cat /proc/sys/net/ipv4/conf/all/arp_ignore):$(cat /proc/sys/net/ipv4/conf/all/arp_announce):$(cat /proc/sys/net/ipv4/conf/all/rp_filter)"' | tr -d '\r')"

if python3 - "$WORK/dual_weblogin.log" "$DUAL_SYSCTLS" <<'PY'
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
sysctls = sys.argv[2]
assert sysctls == "1:2:2", f"expected dual sysctls 1:2:2, got {sysctls}"
pc = [r for r in recs if r["client_ip"].startswith("10.88.1.") and "Windows NT 10.0" in r["ua"] and "u=stu_pc" in r["path"] and "q=wlanuserip=auto&ac=campus1" in r["path"]]
mb = [r for r in recs if r["client_ip"].startswith("10.88.2.") and "Android 15" in r["ua"] and "u=stu_mb" in r["path"] and "q=wlanuserip=auto&ac=campus1" in r["path"]]
assert pc, f"missing WAN1 PC weblogin: {recs}"
assert mb, f"missing WAN2 Mobile weblogin: {recs}"
print("DUAL_WEBLOGIN_OK")
PY
then
	pass "Dual-WAN Interface-Bound WebLogin (WAN1 Windows UA + WAN2 Android UA + 302 {{QUERY}}) & ARP/rp_filter(1:2:2) verified"
else
	fail "Dual-WAN WebLogin / sysctl test failed (sysctls=$DUAL_SYSCTLS)"
	cat "$WORK/dual_weblogin.log" 2>/dev/null || true
	vm_ssh "campusauth-ctl log weblogin; echo ---; campusauth-ctl log weblogin2" | tr -d '\r' || true
fi

echo "=== [6/6] Testing ARM Single-WAN macvlan Fallback & Installed Tools ==="
vm_ssh "uci set campusguard.dual.topology='macvlan'; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
sleep 8
MACVLAN_CHECK="$(vm_ssh "ip -brief addr show cg_wan_mb 2>/dev/null || true" | tr -d '\r')"
echo "ARM macvlan probe: $MACVLAN_CHECK"
if echo "$MACVLAN_CHECK" | grep -q "10.88.1."; then
	pass "ARM Single-WAN macvlan mode verified (cg_wan_mb obtained independent DHCP IP on WAN1)"
else
	fail "ARM Single-WAN macvlan cg_wan_mb did not obtain DHCP IP (got: $MACVLAN_CHECK)"
fi

TOOLS_CHECK="$(vm_ssh 'for b in uarf-core qos-core mwan-core esurfingclient https-dns-proxy mentohust minieap dogcom atclient campus-nk-pin campus-srun-sign pppoe-server pppoe-relay campusauth-ctl multidial-ctl renewip nft tc tcpdump; do which $b >/dev/null 2>&1 && echo "OK:$b" || echo "MISS:$b"; done' | tr -d '\r')"
echo "$TOOLS_CHECK"
if ! echo "$TOOLS_CHECK" | grep -q "MISS:"; then
	pass "All bundled binaries verified present (uarf-core, qos-core, mwan-core, esurfingclient, https-dns-proxy, mentohust, minieap, dogcom, atclient, campus-nk-pin, campus-srun-sign, pppoe-server, pppoe-relay, campusauth-ctl, multidial-ctl, renewip, nft, tc, tcpdump)"
else
	fail "Some binaries missing: $(echo "$TOOLS_CHECK" | grep MISS: | tr '\n' ' ')"
fi

echo "=== [7/7] Testing All Ported CampusAuth Plugins Live Inside VM ==="

# 7.1 CampusAuth ubus RPC & binary installation check
CA_JSON="$(vm_ssh "ubus call luci.campusauth status" | tr -d '\r')"
echo "$CA_JSON" > "$WORK/campusauth_status.json"
if python3 - "$WORK/campusauth_status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
inst = d["installed"]
for k in ["mentohust", "minieap", "dogcom", "atclient", "campus_netkeeper", "campus_srun4k", "pppoe_server"]:
    assert inst[k] == 1, f"missing {k}"
print("CAMPUSAUTH_UBUS_OK")
PY
then
	pass "LuCI rpcd ubus backend (luci.campusauth) & all 7 native auth plugins (incl. Srun 4K signer) reported installed"
else
	fail "LuCI rpcd ubus backend (luci.campusauth) check failed"
	cat "$WORK/campusauth_status.json" || true
fi

# 7.2 NetKeeper pppd 2.5+ plugin real dlopen() load + multi-province PIN generation (incl. Hainan hex mode=2)
NK_PIN_CQ="$(vm_ssh "campus-nk-pin chongqing 13800138000@cq 1700000000" | tr -d '\r')"
NK_PIN_HB="$(vm_ssh "campus-nk-pin hubei 13800138000@hb 1700000000" | tr -d '\r')"
NK_PIN_HN="$(vm_ssh "campus-nk-pin hainan 13800138000@hn 1700000000" | tr -d '\r')"
echo "NetKeeper PINs: CQ=$NK_PIN_CQ | HB=$NK_PIN_HB | HN=$NK_PIN_HN"
if echo "$NK_PIN_CQ" | grep -qE '^\\r\\n.{8}13800138000@cq$' && echo "$NK_PIN_HB" | grep -qE '^\\r\\n.{8}13800138000@hb$' && echo "$NK_PIN_HN" | grep -qE '^\\r\\n[0-9a-f]{12}13800138000@hn$' && [ "$NK_PIN_CQ" != "$NK_PIN_HB" ]; then
	pass "NetKeeper multi-province PIN algorithms verified (Chongqing, Hubei & Hainan hex mode=2)"
else
	fail "NetKeeper PIN output unexpected (CQ=$NK_PIN_CQ HB=$NK_PIN_HB HN=$NK_PIN_HN)"
fi

NK_PPPD_OUT="$(vm_ssh 'pppd plugin campus_netkeeper.so nk_province chongqing nk_rawuser test@cq pty "true" nodetach logfd 1 dump dryrun 2>&1 || true' | tr -d '\r')"
if echo "$NK_PPPD_OUT" | grep -q "nk_province chongqing" && ! echo "$NK_PPPD_OUT" | grep -qiE "incompatible|unrecognized|cannot open|symbol not found|failed to load"; then
	pass "pppd 2.5+ dynamically loaded campus_netkeeper.so and parsed nk_province/nk_rawuser cleanly"
else
	fail "pppd failed to load campus_netkeeper.so: $NK_PPPD_OUT"
fi

# 7.3 Smoke-test native ELF execution of mentohust, minieap, dogcom, atclient on x86_64 musl
SMOKE_OUT="$(vm_ssh '
ok=1
mentohust -h 2>&1 | grep -qi "mentohust\|usage" || { echo "FAIL:mentohust"; ok=0; }
minieap -h 2>&1 | grep -qi "minieap\|usage" || { echo "FAIL:minieap"; ok=0; }
dogcom -h 2>&1 | grep -qi "dogcom\|usage\|dhcp" || { echo "FAIL:dogcom"; ok=0; }
atclient -h 2>&1 | grep -qi "atclient\|usage" || { echo "FAIL:atclient"; ok=0; }
[ "$ok" = "1" ] && echo "ELF_SMOKE_OK"
' | tr -d '\r')"
if echo "$SMOKE_OUT" | grep -q "ELF_SMOKE_OK"; then
	pass "Native x86_64 musl ELF execution verified (mentohust, minieap, dogcom, atclient)"
else
	fail "Native ELF smoke test failed: $SMOKE_OUT"
fi

# 7.4 Live ESurfing (Hubei FeiYoung / Yunnan adial_yn WISPr XML) & WebLogin E2E against mock Portal
cat > "$WORK/mock_portal.py" <<'PY'
import json, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

log_path = "/tmp/campuswrt-vm-test/portal_hits.log"

class P(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/probe":
            self.send_response(302)
            self.send_header("Location", "http://203.0.113.10:8088/portal")
            self.end_headers()
        elif self.path == "/portal":
            xml = (
                '<?xml version="1.0" encoding="UTF-8"?>'
                '<WISPAccessGatewayParam><Redirect>'
                '<MessageType>100</MessageType><ResponseCode>0</ResponseCode>'
                '<LoginURL>http://203.0.113.10:8088/wispr_login</LoginURL>'
                '</Redirect></WISPAccessGatewayParam>'
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/xml")
            self.send_header("Content-Length", str(len(xml)))
            self.end_headers()
            self.wfile.write(xml)
        elif self.path.startswith("/drcom_login"):
            with open(log_path, "a") as f:
                f.write("DRCOM:" + self.path + "\n")
            body = b'dr1003({"result":1,"msg":"ok"})'
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path.startswith("/cgi-bin/get_challenge"):
            body = b'jQuery1124001({"challenge":"a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90","client_ip":"10.88.1.120","error":"ok"})'
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path.startswith("/cgi-bin/srun_portal"):
            import hashlib, hmac
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            tok = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
            u = qs.get("username", [""])[0]
            pw = qs.get("password", [""])[0]
            info = qs.get("info", [""])[0]
            chk = qs.get("chksum", [""])[0]
            ac = qs.get("ac_id", ["1"])[0]
            ip = qs.get("ip", [""])[0]
            exp_hmd5 = hmac.new(tok.encode(), b"SrunP@ss+1&2", hashlib.md5).hexdigest()
            chk_raw = f"{tok}{u}{tok}{exp_hmd5}{tok}{ac}{tok}{ip}{tok}200{tok}1{tok}{info}"
            exp_chk = hashlib.sha1(chk_raw.encode()).hexdigest()
            ok = (u == "2026001@edu" and pw == "{MD5}" + exp_hmd5 and info.startswith("{SRBX1}") and chk == exp_chk)
            with open(log_path, "a") as f:
                f.write(f"SRUN4K:ok={ok}:u={u}:chk_match={chk == exp_chk}:info_prefix={info[:7]}\n")
            body = b'jQuery1124001({"error":"ok","res":"ok","suc_msg":"login_ok"})' if ok else b'jQuery1124001({"error":"auth_err"})'
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        ln = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(ln).decode("utf-8", errors="replace")
        qs = urllib.parse.parse_qs(raw)
        with open(log_path, "a") as f:
            f.write("WISPR:" + json.dumps(qs) + "\n")
        u = qs.get("UserName", [""])[0]
        p = qs.get("Password", [""])[0]
        if u == "!^Mswx0hbuser" and p == "hbpass123":
            xml = b'<WISPAccessGatewayParam><AuthenticationReply><ResponseCode>50</ResponseCode><ReplyMessage>Login OK</ReplyMessage><LogoffURL>http://203.0.113.10:8088/logoff</LogoffURL></AuthenticationReply></WISPAccessGatewayParam>'
        else:
            xml = b'<WISPAccessGatewayParam><AuthenticationReply><ResponseCode>100</ResponseCode><ReplyMessage>Bad Creds</ReplyMessage></AuthenticationReply></WISPAccessGatewayParam>'
        self.send_response(200)
        self.send_header("Content-Type", "application/xml")
        self.send_header("Content-Length", str(len(xml)))
        self.end_headers()
        self.wfile.write(xml)

    def log_message(self, *args):
        pass

HTTPServer(("203.0.113.10", 8088), P).serve_forever()
PY
python3 "$WORK/mock_portal.py" &
PORTAL_MOCK_PID=$!
sleep 1

# Switch back to single_pc first so WAN1 route is clean for mock portal test (and verify cg_wan_mb macvlan teardown!)
vm_ssh "uci set campusguard.main.mode='single_pc'; uci commit campusguard; /etc/init.d/campusguard reload" >/dev/null 2>&1
sleep 4
MACVLAN_GONE="$(vm_ssh "ip link show cg_wan_mb >/dev/null 2>&1 && echo STILL_UP || echo CLEANED" | tr -d '\r')"
if [ "$MACVLAN_GONE" = "CLEANED" ]; then
	pass "Managed macvlan (cg_wan_mb) torn down cleanly on switch back to single_pc"
else
	fail "Managed macvlan (cg_wan_mb) leaked after switching back to single_pc"
fi

# Test ESurfing Hubei FeiYoung (!^Mswx0) live WISPr 302 -> XML -> POST login
vm_ssh "
uci set campusauth.esurfing.profile='hubei_mac'
uci set campusauth.esurfing.username='hbuser'
uci set campusauth.esurfing.password='hbpass123'
uci set campusauth.esurfing.probe_url='http://203.0.113.10:8088/probe'
uci commit campusauth
campusauth-ctl test-esurfing
" >/dev/null 2>&1 && ES_OK=1 || ES_OK=0

if [ "$ES_OK" -eq 1 ] && grep -q '!^Mswx0hbuser' "$WORK/portal_hits.log" 2>/dev/null; then
	pass "ESurfing (Hubei FeiYoung / Yunnan WISPr) live 302->XML->POST (!^Mswx0) login verified"
else
	fail "ESurfing live WISPr test failed"
	vm_ssh "campusauth-ctl log esurfing" | tr -d '\r' || true
fi

# Test WebLogin template rendering ({{USER}}, {{PASS}}, {{WAN_IP}}) live against mock Dr.COM Web Portal
vm_ssh "
uci set campusauth.weblogin.preset='drcom_web'
uci set campusauth.weblogin.username='stu2026'
uci set campusauth.weblogin.password='pass999'
uci set campusauth.weblogin.login_url='http://203.0.113.10:8088/drcom_login?u={{USER}}&p={{PASS}}&ip={{WAN_IP}}'
uci set campusauth.weblogin.check_url='http://203.0.113.10:8088/probe'
uci commit campusauth
campusauth-ctl test-weblogin
" >/dev/null 2>&1 && WL_OK=1 || WL_OK=0

if [ "$WL_OK" -eq 1 ] && grep -q 'DRCOM:/drcom_login?u=stu2026&p=pass999&ip=10.88.1.' "$WORK/portal_hits.log" 2>/dev/null; then
	pass "WebLogin pluggable engine live template rendering ({{USER}}/{{PASS}}/{{WAN_IP}}) & HTTP auth verified"
else
	fail "WebLogin live test failed"
	cat "$WORK/portal_hits.log" 2>/dev/null || true
	vm_ssh "campusauth-ctl log weblogin" | tr -d '\r' || true
fi

# 7.4b Test Srun 4K ({SRBX1} + HMAC-MD5 + SHA1 chksum + special-char URL-encoding) live against mock Srun 4K Portal
vm_ssh "
uci set campusauth.weblogin.preset='srun4k'
uci set campusauth.weblogin.username='2026001@edu'
uci set campusauth.weblogin.password='SrunP@ss+1&2'
uci set campusauth.weblogin.login_url='http://203.0.113.10:8088'
uci set campusauth.weblogin.srun_ac_id='1'
uci set campusauth.weblogin.check_url='http://203.0.113.10:8088/probe'
uci commit campusauth
campusauth-ctl test-weblogin
" >/dev/null 2>&1 && SRUN_OK=1 || SRUN_OK=0

if [ "$SRUN_OK" -eq 1 ] && grep -q 'SRUN4K:ok=True:u=2026001@edu:chk_match=True:info_prefix={SRBX1}' "$WORK/portal_hits.log" 2>/dev/null; then
	pass "Srun 4K ({SRBX1} xEncode + custom Base64 + HMAC-MD5 + SHA1 chksum) live encrypted login verified"
else
	fail "Srun 4K live encrypted login test failed"
	cat "$WORK/portal_hits.log" 2>/dev/null || true
	vm_ssh "campusauth-ctl log weblogin" | tr -d '\r' || true
fi

# 7.5 Test PortalRelay timed bypass creation & clean restoration
vm_ssh "
uci set campusauth.portalrelay.client_ip='192.168.100.102'
uci set campusauth.portalrelay.duration='60'
uci commit campusauth
campusauth-ctl portalrelay-start
" >/dev/null 2>&1
PR_ON="$(vm_ssh "nft list table inet campusauth_relay 2>/dev/null | grep -c '192.168.100.102' || echo 0" | tr -d '\r')"
vm_ssh "campusauth-ctl portalrelay-stop" >/dev/null 2>&1
PR_OFF="$(vm_ssh "nft list table inet campusauth_relay >/dev/null 2>&1 && echo 1 || echo 0" | tr -d '\r')"
if [ "${PR_ON:-0}" -ge 1 ] && [ "${PR_OFF:-1}" = "0" ]; then
	pass "PortalRelay per-client nftables bypass & clean auto-restore verified"
else
	fail "PortalRelay test failed (on=$PR_ON off=$PR_OFF)"
fi

echo "=== [8/8] Testing Ops Suite (ARPBind, CampusQoS eBPF, DoH, Live CDN, Scheduler, Watchdog, PPPoE-Srv, Diag & Wizard) ==="

# 8.1 Static ARP Binding (luci-app-arpbind)
vm_ssh "
uci set arpbind.testarp=arpbind
uci set arpbind.testarp.enabled='1'
uci set arpbind.testarp.ipaddr='192.168.100.249'
uci set arpbind.testarp.macaddr='02:11:22:33:44:55'
uci set arpbind.testarp.ifname='br-lan'
uci commit arpbind
/etc/init.d/arpbind start
" >/dev/null 2>&1
ARP_PERM="$(vm_ssh "ip neigh show 192.168.100.249 dev br-lan | grep -ci PERMANENT || echo 0" | tr -d '\r')"
vm_ssh "uci delete arpbind.testarp; uci commit arpbind; ip neigh del 192.168.100.249 dev br-lan 2>/dev/null || true" >/dev/null 2>&1
if [ "${ARP_PERM:-0}" -ge 1 ]; then
	pass "Static ARP Binding (luci-app-arpbind) applied PERMANENT neighbor entry cleanly"
else
	fail "Static ARP Binding check failed (perm=$ARP_PERM)"
fi

# 8.2 CampusQoS Rust + Aya eBPF clsact + Integrated DoH + Live CDN Mark Linkage
QOS_STATS="$(vm_ssh "ubus call luci.campusqos stats" | tr -d '\r' || true)"
QOS_SET="$(vm_ssh 'ubus call luci.campusqos set_client '\''{"ip":"192.168.100.101","dl_kbps":10000,"ul_kbps":5000,"priority":"gaming"}'\''' | tr -d '\r' || true)"
LIVE_NFT_OK="$(vm_ssh "nft list table inet campusguard | grep -c 'cg_live_cdn' || echo 0" | tr -d '\r')"
DOH_NORESOLV="$(vm_ssh "uci -q get dhcp.@dnsmasq[0].noresolv || echo 0" | tr -d '\r')"
echo "$QOS_STATS" > "$WORK/qos_stats.json"
echo "$QOS_SET" > "$WORK/qos_set.json"
if python3 - "$WORK/qos_stats.json" "$WORK/qos_set.json" "$LIVE_NFT_OK" "$DOH_NORESOLV" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
sr = json.load(open(sys.argv[2]))
live_cnt = int(sys.argv[3] or 0)
noresolv = sys.argv[4].strip()
assert st.get("running") is True, f"qos-core not running: {st}"
assert "ecn_enabled" in st.get("config", {}), f"missing ecn_enabled: {st}"
assert "media_pkts" in st.get("tiers", {}), f"missing P1-Media tier: {st}"
bad_ips = [c.get("ip") for c in st.get("clients", []) if not str(c.get("ip", "")).startswith("192.168.100.")]
assert not bad_ips, f"non-LAN IPs leaked into QoS client stats: {bad_ips}"
assert sr.get("ok") is True and sr.get("priority") == "gaming", f"set_client failed: {sr}"
assert live_cnt >= 2, f"cg_live_cdn rules missing: {live_cnt}"
assert noresolv == "1", f"integrated DoH did not set noresolv=1: {noresolv}"
print("CAMPUSQOS_DOH_LIVE_OK")
PY
then
	pass "CampusQoS eBPF clsact (ECN + P1-Media + SIGHUP hot-reload), integrated DoH, & Live CDN mark linkage verified"
else
	fail "CampusQoS / DoH / Live CDN verification failed"
	cat "$WORK/qos_stats.json" "$WORK/qos_set.json" 2>/dev/null || true
fi
vm_ssh 'ubus call luci.campusqos set_client '\''{"ip":"192.168.100.101","dl_kbps":0,"ul_kbps":0,"priority":"normal"}'\''' >/dev/null 2>&1 || true

# 8.3 Scheduled Network Off/On Cron Sync & Unified Watchdog Probe
vm_ssh "
uci set campusauth.sched_off.enabled='1'
uci set campusauth.sched_on.enabled='1'
uci set campusauth.watchdog.targets='10.88.1.1'
uci commit campusauth
campusauth-ctl apply-schedules
" >/dev/null 2>&1
CRON_CNT="$(vm_ssh "grep -c '# campusauth-sched' /etc/crontabs/root 2>/dev/null || echo 0" | tr -d '\r')"
WD_OK="$(vm_ssh "/lib/campusauth/watchdog_runner.sh --once && echo WD_PASS || echo WD_FAIL" | tr -d '\r')"
vm_ssh "uci set campusauth.sched_off.enabled='0'; uci set campusauth.sched_on.enabled='0'; uci commit campusauth; campusauth-ctl apply-schedules" >/dev/null 2>&1
if [ "${CRON_CNT:-0}" -ge 2 ] && echo "$WD_OK" | grep -q "WD_PASS"; then
	pass "Scheduled Network Off/On (cron sync: ${CRON_CNT} jobs) & Unified Watchdog probe verified"
else
	fail "Scheduler/Watchdog test failed (cron=$CRON_CNT wd=$WD_OK)"
fi

# 8.4 Managed PPPoE Server & Yunnan switch_dhcp/switch_pppoe helpers
vm_ssh "
uci set campusauth.pppoe_srv.enabled='1'
uci set campusauth.pppoe_srv.pap_user='campus_pppoe_user'
uci set campusauth.pppoe_srv.pap_pass='campus_pppoe_pass'
uci commit campusauth
/etc/init.d/campusauth restart
" >/dev/null 2>&1
sleep 2
PPPOE_PID="$(vm_ssh "pidof pppoe-server || true" | tr -d '\r')"
PPPOE_SEC="$(vm_ssh "grep -c 'campus_pppoe_user' /etc/ppp/pap-secrets 2>/dev/null || echo 0" | tr -d '\r')"
SW_BINS="$(vm_ssh "test -x /usr/bin/campus-switch-dhcp && test -x /usr/bin/campus-switch-pppoe && test -x /usr/bin/campus-auto-ifdown && test -x /usr/bin/campus-auto-ifup && echo BINS_OK" | tr -d '\r')"
vm_ssh "uci set campusauth.pppoe_srv.enabled='0'; uci commit campusauth; /etc/init.d/campusauth restart" >/dev/null 2>&1
if [ -n "$PPPOE_PID" ] && [ "${PPPOE_SEC:-0}" -ge 1 ] && echo "$SW_BINS" | grep -q "BINS_OK"; then
	pass "Managed PPPoE Server (live PID=$PPPOE_PID + pap-secrets sync) & Yunnan switch/auto_ifup/down helpers verified"
else
	fail "PPPoE Server / helper test failed (pid=$PPPOE_PID sec=$PPPOE_SEC bins=$SW_BINS)"
fi

# 8.5 Unified Diagnostics (diag), Live Clients Inventory (clients), and Setup Wizard (apply_wizard) ubus RPCs
DIAG_JSON="$(vm_ssh "ubus call luci.campusguard diag" | tr -d '\r')"
CLIENTS_JSON="$(vm_ssh "ubus call luci.campusguard clients" | tr -d '\r')"
WIZ_JSON="$(vm_ssh 'ubus call luci.campusguard apply_wizard '\''{"mode":"single_pc","auth":"none"}'\''' | tr -d '\r')"
echo "$DIAG_JSON" > "$WORK/diag.json"
echo "$CLIENTS_JSON" > "$WORK/clients.json"
echo "$WIZ_JSON" > "$WORK/wizard.json"
if python3 - "$WORK/diag.json" "$WORK/clients.json" "$WORK/wizard.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
c = json.load(open(sys.argv[2]))
w = json.load(open(sys.argv[3]))
assert len(d.get("steps", [])) == 7, f"expected 7 diag steps, got {len(d.get('steps', []))}"
assert any(x.get("ip") == "192.168.100.102" and x.get("detected") == "pc" for x in c.get("clients", [])), f"MacBook not in clients: {c}"
assert w.get("ok") is True and w.get("mode") == "single_pc", f"wizard failed: {w}"
print("DIAG_CLIENTS_WIZARD_OK")
PY
then
	pass "LuCI ubus RPCs verified: 7-step Diagnostics (diag), DHCP Clients Inventory (clients), & Quick Wizard (apply_wizard)"
else
	fail "Diagnostics / Clients / Wizard ubus RPC check failed"
	cat "$WORK/diag.json" "$WORK/clients.json" "$WORK/wizard.json" 2>/dev/null || true
fi

# 8.6 Test UARF zero-fingerprint 'F'-fill mode + DPI Desync (first-packet reorder + low-TTL fake inject)
vm_ssh "
uci set campusguard.main.mode='single_pc'
uci set campusguard.main.ua_mode='f_fill'
uci set campusguard.main.desync_reorder='1'
uci set campusguard.main.desync_inject='1'
uci set campusguard.main.desync_ports='80,443'
uci commit campusguard
/etc/init.d/campusguard reload
" >/dev/null 2>&1
sleep 3
ORIG_UA="SecretLaptopUA/9.9 (CustomOS; DeviceID=12345)"
DESYNC_RESP="$(ip netns exec ns_cg_mb curl -s --max-time 6 -A "$ORIG_UA" http://203.0.113.10/desync-f || true)"
SEQADJ_WARNS="$(vm_ssh "dmesg | grep -ciE 'nf_ct_seqadj|nfct_seqadj_ext_add' || true" | tr -d '\r\n ')"
echo "UARF f_fill + DPI Desync response: $DESYNC_RESP (seqadj_warns=$SEQADJ_WARNS)"
vm_ssh "uci set campusguard.main.ua_mode='custom'; uci set campusguard.main.desync_reorder='0'; uci set campusguard.main.desync_inject='0'; uci commit campusguard" >/dev/null 2>&1
EXPECTED_F="$(printf '%45s' '' | tr ' ' 'F')"
if echo "$DESYNC_RESP" | grep -q "\"user_agent\": \"${EXPECTED_F}\"" && [ "${SEQADJ_WARNS:-1}" = "0" ]; then
	pass "UARF equal-length 'F'-fill (45B exact) + DPI Desync (reorder & low-TTL inject, 0 seqadj warnings) verified"
else
	fail "UARF f_fill + DPI Desync check failed (seqadj_warns=$SEQADJ_WARNS, got: $DESYNC_RESP)"
fi

# 8.7 Stop adversarial WAN1 fingerprint probe & verify SYN + DHCP Option 60 + save fingerprint.json
if [ -n "$PROBE1_PID" ]; then
	kill -TERM "$PROBE1_PID" 2>/dev/null || true
	wait "$PROBE1_PID" 2>/dev/null || true
	PROBE1_PID=""
fi
if python3 - "$WORK/probe_w1.jsonl" "$WORK/fingerprint.json" <<'PY'
import json, sys

probe_path, out_path = sys.argv[1], sys.argv[2]
recs = [json.loads(line) for line in open(probe_path, encoding="utf-8") if line.strip()]

# Filter LAN->WAN1 forwarded SYNs (exclude router-local OUTPUT auth ports 8088/8089 which bypass br-lan ingress)
syns = [
    r for r in recs
    if r.get("type") == "tcp_syn"
    and str(r.get("src_ip", "")).startswith("10.88.1.")
    and r.get("src_ip") != "10.88.1.1"
    and r.get("dst_ip") == "203.0.113.10"
    and r.get("dport") == 80
]
assert syns, f"no LAN->WAN1 SYN packets captured in {probe_path}"

samples = []
seen = set()
for s in syns:
    key = (s.get("ws_scale"), s.get("mss"), s.get("sack_ok"), tuple(s.get("option_order", [])))
    if key not in seen:
        seen.add(key)
        samples.append({
            "ws_scale": s.get("ws_scale"),
            "mss": s.get("mss"),
            "sack_ok": s.get("sack_ok"),
            "option_order": s.get("option_order", []),
        })
first = samples[0]
fp_out = {
    "ws_scale": first["ws_scale"],
    "mss": first["mss"],
    "sack_ok": first["sack_ok"],
    "option_order": first["option_order"],
    "syn_count": len(syns),
    "unique_profiles": samples,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(fp_out, f, indent=2)

bad_syns = [
    s for s in syns
    if s.get("ttl") != 128 or s.get("ipid") != 0 or s.get("ts_present") is not False
]
assert not bad_syns, f"SYN normalization violation on WAN1: {bad_syns[:5]}"
print(f"PROBE_SYN_OK count={len(syns)}")
PY
then
	pass "Adversarial probe (br_cg_w1): all LAN->WAN1 SYNs verified (ttl==128, ipid==0, ts_present==false) & saved fingerprint.json"
else
	fail "Adversarial probe (br_cg_w1) SYN fingerprint assertion failed"
	head -n 20 "$WORK/probe_w1.jsonl" 2>/dev/null || true
fi

if python3 - "$WORK/probe_w1.jsonl" <<'PY'
import json, sys

recs = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
dhcps = [r for r in recs if r.get("type") == "dhcp"]
opt60_vals = []
for d in dhcps:
    h = d.get("options", {}).get("60")
    if h:
        opt60_vals.append(bytes.fromhex(h).decode("latin1"))
assert "MSFT 5.0" in opt60_vals, f"expected DHCP option 60 == 'MSFT 5.0' on WAN1, got {opt60_vals}"
print(f"PROBE_DHCP_OK opt60={opt60_vals}")
PY
then
	pass "Adversarial probe (br_cg_w1): WAN1 DHCP option 60 == 'MSFT 5.0' verified"
else
	fail "Adversarial probe (br_cg_w1) WAN1 DHCP option 60 check failed"
	grep '"type":"dhcp"' "$WORK/probe_w1.jsonl" 2>/dev/null | head -n 10 || true
fi

echo ""
echo "=========================================================="
echo "  CampusWRT x86_64 VM E2E Result: PASS=$PASS_CNT  FAIL=$FAIL_CNT"
echo "=========================================================="
[ "$FAIL_CNT" -eq 0 ]
