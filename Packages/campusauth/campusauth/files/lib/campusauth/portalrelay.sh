#!/bin/sh
# SPDX-License-Identifier: MIT
# PortalRelay Timed Captive-Portal Assist Mode
# Temporarily exempts a LAN client (or pauses CampusGuard) for N seconds so
# phones/PCs can complete interactive Captive Portal / CAPTCHA login, then
# automatically restores full CampusGuard protection.

. /lib/functions.sh
. /lib/campusauth/common.sh

ca_init_runtime
STATE_FILE="/tmp/campusauth/portalrelay.state"
TIMER_PID_FILE="/tmp/campusauth/portalrelay.timer.pid"
TOKEN_FILE="/tmp/campusauth/portalrelay.token"
LOCK_FILE="/tmp/campusauth/portalrelay.lock"
LOG="/tmp/campusauth/portalrelay.log"

log_msg() {
	printf '%s [portalrelay] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

stop_relay_unlocked() {
	local expect_tok="${1:-}"
	if [ -n "$expect_tok" ]; then
		local cur_tok=""
		[ -f "$TOKEN_FILE" ] && cur_tok="$(cat "$TOKEN_FILE" 2>/dev/null || true)"
		[ "$cur_tok" = "$expect_tok" ] || return 0
	fi
	rm -f "$TOKEN_FILE"
	if [ -f "$TIMER_PID_FILE" ]; then
		kill "$(cat "$TIMER_PID_FILE" 2>/dev/null)" 2>/dev/null || true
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

stop_relay() {
	local expect_tok="${1:-}"
	lock "$LOCK_FILE"
	stop_relay_unlocked "$expect_tok"
	lock -u "$LOCK_FILE"
}

start_relay() {
	config_load campusauth
	local client_ip duration
	config_get client_ip portalrelay client_ip ""
	config_get duration portalrelay duration "300"
	case "$duration" in ''|*[!0-9]*) duration=300 ;; esac
	[ "$duration" -ge 15 ] 2>/dev/null || duration=300

	# Strict IPv4 validation (0..255 per octet) before emitting nftables syntax
	if [ -n "$client_ip" ] && ! ca_valid_ipv4 "$client_ip"; then
		log_msg "ERROR: invalid client_ip '${client_ip}'; aborting PortalRelay"
		return 1
	fi

	lock "$LOCK_FILE"
	stop_relay_unlocked

	local prev_cg tok
	prev_cg="$(uci -q get campusguard.main.enabled || echo 0)"
	tok="$$.$(date +%s)"

	if [ -n "$client_ip" ]; then
		# Per-client surgical bypass: mark 0x200cf at forward (filter - 10) AND postrouting (mangle - 6)
		# so campusguard forward_guard (filter - 5), postrouting_uarf (mangle - 5), and postrouting_mangle (mangle 0)
		# all honor the bypass cleanly while preserving upper 12 bits (dual-WAN + QoS media).
		nft delete table inet campusauth_relay 2>/dev/null || true
		if ! nft -f - <<EOF
table inet campusauth_relay {
    chain prerouting_bypass {
        type nat hook prerouting priority dstnat - 40; policy accept;
        ip saddr ${client_ip} accept
    }
    chain forward_bypass {
        type filter hook forward priority filter - 10; policy accept;
        ip saddr ${client_ip} meta mark set meta mark & 0xfff00000 | 0x200cf
        ip daddr ${client_ip} meta mark set meta mark & 0xfff00000 | 0x200cf
    }
    chain postrouting_bypass {
        type filter hook postrouting priority mangle - 6; policy accept;
        ip saddr ${client_ip} meta mark set meta mark & 0xfff00000 | 0x200cf
    }
}
EOF
		then
			log_msg "ERROR: failed to load campusauth_relay nftables table for ${client_ip}"
			lock -u "$LOCK_FILE"
			return 1
		fi
		printf '%s\n' "per_client:${client_ip}" > "$STATE_FILE"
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

	printf '%s\n' "$tok" > "$TOKEN_FILE"
	# Background auto-revert watchdog bound to generation token so stale timers never kill newer windows
	(
		sleep "$duration"
		/lib/campusauth/portalrelay.sh stop-token "$tok" >/dev/null 2>&1
	) &
	echo "$!" > "$TIMER_PID_FILE"
	lock -u "$LOCK_FILE"
}

case "${1:-status}" in
	start)      start_relay ;;
	stop)       stop_relay ;;
	stop-token) stop_relay "${2:-}" ;;
	status)
		if [ -f "$STATE_FILE" ]; then
			echo "active"
		else
			echo "inactive"
		fi
		;;
esac
