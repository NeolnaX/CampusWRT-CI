#!/bin/sh
# SPDX-License-Identifier: MIT
# PortalRelay Timed Captive-Portal Assist Mode
# Temporarily exempts a LAN client (or pauses CampusGuard) for N seconds so
# phones/PCs can complete interactive Captive Portal / CAPTCHA login, then
# automatically restores full CampusGuard protection.

. /lib/functions.sh

mkdir -p /tmp/campusauth
STATE_FILE="/tmp/campusauth/portalrelay.state"
TIMER_PID_FILE="/tmp/campusauth/portalrelay.timer.pid"
LOG="/tmp/campusauth/portalrelay.log"

log_msg() {
	printf '%s [portalrelay] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
}

stop_relay() {
	if [ -f "$TIMER_PID_FILE" ]; then
		kill "$(cat "$TIMER_PID_FILE")" 2>/dev/null || true
		rm -f "$TIMER_PID_FILE"
	fi
	if [ -f "$STATE_FILE" ]; then
		local prev_cg
		prev_cg="$(cat "$STATE_FILE")"
		rm -f "$STATE_FILE"
		nft delete table inet campusauth_relay 2>/dev/null || true
		if [ "$prev_cg" = "paused_full" ] && [ -x /etc/init.d/campusguard ]; then
			/etc/init.d/campusguard start >/dev/null 2>&1 || true
		fi
		if [ "$(uci -q get campusauth.portalrelay.enabled)" = "1" ]; then
			uci set campusauth.portalrelay.enabled='0'
			uci commit campusauth
		fi
		log_msg "PortalRelay stopped; CampusGuard protection restored (prev=${prev_cg})"
	fi
}

start_relay() {
	config_load campusauth
	local client_ip duration
	config_get client_ip portalrelay client_ip ""
	config_get duration portalrelay duration "300"
	[ "$duration" -ge 15 ] 2>/dev/null || duration=300

	# Strict IPv4 validation before emitting nftables syntax
	if [ -n "$client_ip" ] && ! printf '%s' "$client_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
		log_msg "ERROR: invalid client_ip '${client_ip}'; aborting PortalRelay"
		return 1
	fi

	stop_relay

	local prev_cg
	prev_cg="$(uci -q get campusguard.main.enabled || echo 0)"

	if [ -n "$client_ip" ]; then
		printf '%s\n' "per_client:${client_ip}" > "$STATE_FILE"
		# Per-client surgical bypass: exempt this LAN IP from DNS hijack, HttpDNS/IPv6 block, UARF NFQUEUE, and forced TTL rewrite
		nft -f - <<EOF
table inet campusauth_relay {
    chain prerouting_bypass {
        type nat hook prerouting priority dstnat - 40; policy accept;
        ip saddr ${client_ip} accept
    }
    chain forward_bypass {
        type filter hook forward priority filter - 10; policy accept;
        ip saddr ${client_ip} accept
    }
    chain postrouting_bypass {
        type filter hook postrouting priority mangle - 6; policy accept;
        ip saddr ${client_ip} meta mark set meta mark & 0xf0000000 | 0x200cf
    }
}
EOF
		log_msg "PortalRelay active for client ${client_ip} (auto-revert in ${duration}s)"
	else
		# Full-LAN temporary pause of CampusGuard during initial portal popup (zero flash wear)
		if [ "$prev_cg" = "1" ] && [ -x /etc/init.d/campusguard ]; then
			printf '%s\n' "paused_full" > "$STATE_FILE"
			/etc/init.d/campusguard stop >/dev/null 2>&1 || true
		else
			printf '%s\n' "none" > "$STATE_FILE"
		fi
		log_msg "PortalRelay full-LAN captive-portal window active (auto-revert in ${duration}s)"
	fi

	# Background auto-revert watchdog
	(
		sleep "$duration"
		/lib/campusauth/portalrelay.sh stop >/dev/null 2>&1
	) &
	echo "$!" > "$TIMER_PID_FILE"
}

case "${1:-status}" in
	start)  start_relay ;;
	stop)   stop_relay ;;
	status)
		if [ -f "$STATE_FILE" ]; then
			echo "active"
		else
			echo "inactive"
		fi
		;;
esac
