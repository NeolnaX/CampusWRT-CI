#!/bin/sh
# SPDX-License-Identifier: MIT
# CampusGuard IPv6 Anti-Detection Policy Orchestrator
# Modes:
#   1) ipv6_guard=1                -> Strict IPv4-only (block LAN IPv6 forward + suppress LAN RA/DHCPv6 to prevent leak & Happy Eyeballs stalls)
#   2) ipv6_guard=0, ipv6_nat66=1  -> Single-Terminal NAT66 Disguise (private ULA-only LAN + ra_default=1 + WAN accept_ra=2 + nft masquerade + Hop Limit/DSCP norm)
#   3) ipv6_guard=0, ipv6_nat66=0  -> Native IPv6 passthrough (restore original odhcpd/network settings)

. /lib/functions.sh
. /lib/functions/network.sh

CG_IPV6_BACKUP="/etc/campusguard/ipv6_orig.env"
CG_IPV6_BACKUP_LEGACY="/tmp/campusguard/ipv6_orig.env"

_cg_save_orig_ipv6() {
	[ -f "$CG_IPV6_BACKUP" ] && return 0
	mkdir -p /etc/campusguard 2>/dev/null || true
	local cur_ra cur_d6 cur_ndp cur_radef cur_ip6cls
	cur_ra="$(uci -q get dhcp.lan.ra || echo server)"
	cur_d6="$(uci -q get dhcp.lan.dhcpv6 || echo server)"
	cur_ndp="$(uci -q get dhcp.lan.ndp || true)"
	cur_radef="$(uci -q get dhcp.lan.ra_default || true)"
	cur_ip6cls="$(uci -q get network.lan.ip6class || true)"
	# Upgrade safety: older versions stored ipv6_orig.env in /tmp (wiped on reboot),
	# leaving dhcp.lan.ra='disabled' & dhcpv6='disabled' persisted. Avoid poisoning
	# the new persistent backup with CampusGuard's own disabled state.
	if [ "$cur_ra" = "disabled" ] && [ "$cur_d6" = "disabled" ]; then
		cur_ra="server"
		cur_d6="server"
	fi
	{
		printf 'ORIG_RA=%s\n' "'${cur_ra}'"
		printf 'ORIG_DHCPV6=%s\n' "'${cur_d6}'"
		printf 'ORIG_NDP=%s\n' "'${cur_ndp}'"
		printf 'ORIG_RA_DEF=%s\n' "'${cur_radef}'"
		printf 'ORIG_IP6CLASS=%s\n' "'${cur_ip6cls}'"
	} > "$CG_IPV6_BACKUP" 2>/dev/null || {
		mkdir -p /tmp/campusguard
		{
			printf 'ORIG_RA=%s\n' "'${cur_ra}'"
			printf 'ORIG_DHCPV6=%s\n' "'${cur_d6}'"
			printf 'ORIG_NDP=%s\n' "'${cur_ndp}'"
			printf 'ORIG_RA_DEF=%s\n' "'${cur_radef}'"
			printf 'ORIG_IP6CLASS=%s\n' "'${cur_ip6cls}'"
		} > "$CG_IPV6_BACKUP_LEGACY"
	}
	rm -f "$CG_IPV6_BACKUP_LEGACY" 2>/dev/null || true
}

cg_apply_ipv6_policy() {
	local ipv6_guard="${1:-1}"
	local ipv6_nat66="${2:-0}"
	local wan_pc_iface="${3:-wan}"

	_cg_save_orig_ipv6

	local dhcp_changed=0 net_changed=0
	local cur_ra cur_d6 cur_ndp cur_radef cur_ip6cls cur_ula
	cur_ra="$(uci -q get dhcp.lan.ra || true)"
	cur_d6="$(uci -q get dhcp.lan.dhcpv6 || true)"
	cur_ndp="$(uci -q get dhcp.lan.ndp || true)"
	cur_radef="$(uci -q get dhcp.lan.ra_default || true)"
	cur_ip6cls="$(uci -q get network.lan.ip6class || true)"
	cur_ula="$(uci -q get network.globals.ula_prefix || true)"

	if [ "$ipv6_guard" = "1" ]; then
		# Strict IPv4-only leak guard: stop advertising IPv6 on LAN so phones do not stall
		# trying IPv6 first or obtain multiple global SLAAC addresses.
		if [ "$cur_ra" != "disabled" ]; then
			uci -q set dhcp.lan.ra='disabled' && dhcp_changed=1
		fi
		if [ "$cur_d6" != "disabled" ]; then
			uci -q set dhcp.lan.dhcpv6='disabled' && dhcp_changed=1
		fi
		if [ -n "$cur_ndp" ] && [ "$cur_ndp" != "disabled" ]; then
			uci -q set dhcp.lan.ndp='disabled' && dhcp_changed=1
		fi
		if [ -n "$cur_radef" ]; then
			uci -q delete dhcp.lan.ra_default && dhcp_changed=1
		fi
	elif [ "$ipv6_nat66" = "1" ]; then
		# Single-Terminal NAT66 Disguise:
		# 1) Force LAN clients onto private ULA prefix ONLY (ip6class='local') so zero global
		#    delegated client addresses leak to upstream;
		# 2) Advertise router as default IPv6 gateway (ra_default=1) so clients route IPv6 via NAT66;
		# 3) Enable forwarding + WAN accept_ra=2 so router retains upstream SLAAC default route.
		if [ -z "$cur_ula" ]; then
			uci -q set network.globals.ula_prefix='fd00:ca10::/48' && net_changed=1
		fi
		if [ "$cur_ip6cls" != "local" ]; then
			uci -q delete network.lan.ip6class 2>/dev/null || true
			uci -q add_list network.lan.ip6class='local' && net_changed=1
		fi
		if [ "$cur_ra" != "server" ]; then
			uci -q set dhcp.lan.ra='server' && dhcp_changed=1
		fi
		if [ "$cur_d6" != "server" ]; then
			uci -q set dhcp.lan.dhcpv6='server' && dhcp_changed=1
		fi
		if [ "$cur_radef" != "1" ]; then
			uci -q set dhcp.lan.ra_default='1' && dhcp_changed=1
		fi
		if [ -n "$cur_ndp" ] && [ "$cur_ndp" != "disabled" ]; then
			uci -q set dhcp.lan.ndp='disabled' && dhcp_changed=1
		fi

		sysctl -qw net.ipv6.conf.all.forwarding=1 2>/dev/null || true
		local wan_dev=""
		network_flush_cache
		network_get_device wan_dev "$wan_pc_iface"
		[ -n "$wan_dev" ] && sysctl -qw "net.ipv6.conf.${wan_dev}.accept_ra=2" 2>/dev/null || true
		sysctl -qw net.ipv6.conf.default.accept_ra=2 2>/dev/null || true
	else
		# Native IPv6 passthrough: restore original settings
		cg_restore_ipv6_policy
		return 0
	fi

	if [ "$net_changed" -eq 1 ]; then
		uci commit network
		ubus call network reload >/dev/null 2>&1 || true
	fi
	if [ "$dhcp_changed" -eq 1 ]; then
		uci commit dhcp
		[ -x /etc/init.d/odhcpd ] && /etc/init.d/odhcpd reload >/dev/null 2>&1 || true
	fi
}

cg_restore_ipv6_policy() {
	local backup_file=""
	if [ -f "$CG_IPV6_BACKUP" ]; then
		backup_file="$CG_IPV6_BACKUP"
	elif [ -f "$CG_IPV6_BACKUP_LEGACY" ]; then
		backup_file="$CG_IPV6_BACKUP_LEGACY"
	else
		return 0
	fi
	local ORIG_RA="server" ORIG_DHCPV6="server" ORIG_NDP="" ORIG_RA_DEF="" ORIG_IP6CLASS=""
	# shellcheck source=/dev/null
	. "$backup_file"
	# Guard against poisoned legacy /tmp backup saved after an earlier reboot
	if [ "$ORIG_RA" = "disabled" ] && [ "$ORIG_DHCPV6" = "disabled" ]; then
		ORIG_RA="server"
		ORIG_DHCPV6="server"
	fi

	local dhcp_changed=0 net_changed=0
	if [ "$(uci -q get dhcp.lan.ra || true)" != "$ORIG_RA" ]; then
		[ -n "$ORIG_RA" ] && uci -q set "dhcp.lan.ra=${ORIG_RA}" || uci -q delete dhcp.lan.ra
		dhcp_changed=1
	fi
	if [ "$(uci -q get dhcp.lan.dhcpv6 || true)" != "$ORIG_DHCPV6" ]; then
		[ -n "$ORIG_DHCPV6" ] && uci -q set "dhcp.lan.dhcpv6=${ORIG_DHCPV6}" || uci -q delete dhcp.lan.dhcpv6
		dhcp_changed=1
	fi
	if [ "$(uci -q get dhcp.lan.ndp || true)" != "$ORIG_NDP" ]; then
		[ -n "$ORIG_NDP" ] && uci -q set "dhcp.lan.ndp=${ORIG_NDP}" || uci -q delete dhcp.lan.ndp
		dhcp_changed=1
	fi
	if [ "$(uci -q get dhcp.lan.ra_default || true)" != "$ORIG_RA_DEF" ]; then
		[ -n "$ORIG_RA_DEF" ] && uci -q set "dhcp.lan.ra_default=${ORIG_RA_DEF}" || uci -q delete dhcp.lan.ra_default
		dhcp_changed=1
	fi
	if [ "$(uci -q get network.lan.ip6class || true)" != "$ORIG_IP6CLASS" ]; then
		uci -q delete network.lan.ip6class 2>/dev/null || true
		[ -n "$ORIG_IP6CLASS" ] && uci -q add_list "network.lan.ip6class=${ORIG_IP6CLASS}"
		net_changed=1
	fi

	rm -f "$CG_IPV6_BACKUP" "$CG_IPV6_BACKUP_LEGACY" 2>/dev/null || true

	if [ "$net_changed" -eq 1 ]; then
		uci commit network
		ubus call network reload >/dev/null 2>&1 || true
	fi
	if [ "$dhcp_changed" -eq 1 ]; then
		uci commit dhcp
		[ -x /etc/init.d/odhcpd ] && /etc/init.d/odhcpd reload >/dev/null 2>&1 || true
	fi
}
