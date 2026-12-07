#!/bin/sh
# SPDX-License-Identifier: MIT
# Runtime DNS telemetry blocklist & DoH/AAAA hygiene (writes only to /tmp)

CG_DNS_CONF="/tmp/dnsmasq.d/campusguard.conf"

cg_apply_dns_rules() {
	local mode="$1"
	local telemetry="$2"
	local filter_aaaa="$3"
	local ntp_hijack="$4"
	local changed_dhcp=0
	local changed_sys=0

	mkdir -p /tmp/dnsmasq.d

	if [ "$(uci -q get dhcp.@dnsmasq[0].confdir)" != "/tmp/dnsmasq.d" ]; then
		uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
		changed_dhcp=1
	fi

	local cur_aaaa
	cur_aaaa="$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)"
	if [ "$cur_aaaa" != "$filter_aaaa" ]; then
		uci set "dhcp.@dnsmasq[0].filter_aaaa=${filter_aaaa}"
		changed_dhcp=1
	fi

	if [ "$telemetry" = "1" ]; then
		local tmpf="/tmp/campusguard-dns.tmp"
		cat > "$tmpf" <<'EOF'
# CampusGuard anti-telemetry & sharing-probe blocklist
address=/android.bugly.qq.com/0.0.0.0
address=/mobilelog.upqzfile.com/0.0.0.0
address=/dig.bdurl.net/0.0.0.0
address=/live-play.acgvideo.com/0.0.0.0
address=/btrace.qq.com/0.0.0.1
address=/rs1.qq.com/0.0.0.1
address=/rs2.qq.com/0.0.0.1
address=/ts1.qq.com/0.0.0.1
address=/ts2.qq.com/0.0.0.1
address=/epdg.epc.mnc011.mcc460.pub.3gppnetwork.org/0.0.0.0
server=/in-addr.arpa/
server=/ip6.arpa/
server=/ipv4only.arpa/
EOF
		if [ "$mode" = "single_mb" ]; then
			cat >> "$tmpf" <<'EOF'
address=/www.msftncsi.com/131.107.255.255
address=/dns.msftncsi.com/131.107.255.255
address=/www.msftconnecttest.com/2.19.198.170
EOF
		fi
		if [ ! -f "$CG_DNS_CONF" ] || ! cmp -s "$tmpf" "$CG_DNS_CONF"; then
			mv -f "$tmpf" "$CG_DNS_CONF"
			changed_dhcp=1
		else
			rm -f "$tmpf"
		fi
	else
		if [ -f "$CG_DNS_CONF" ]; then
			rm -f "$CG_DNS_CONF"
			changed_dhcp=1
		fi
	fi

	if [ "$changed_dhcp" -eq 1 ]; then
		uci commit dhcp
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
	fi

	# Enable local NTP server when NTP hijack is enabled so udp/123 redirect succeeds
	if [ "$ntp_hijack" = "1" ]; then
		if [ "$(uci -q get system.ntp.enable_server)" != "1" ]; then
			uci set system.ntp.enable_server='1'
			changed_sys=1
		fi
	fi

	if [ "$changed_sys" -eq 1 ]; then
		uci commit system
		/etc/init.d/sysntpd restart >/dev/null 2>&1 || true
	fi
}

cg_clear_dns_rules() {
	if [ -f "$CG_DNS_CONF" ]; then
		rm -f "$CG_DNS_CONF"
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
	fi
}
