#!/bin/sh
# SPDX-License-Identifier: MIT
# Clean-room DHCP client fingerprint profiles using native OpenWrt netifd UCI options
# (No patching of /lib/netifd/proto/dhcp.sh required; works across x86_64 & ARM)

cg_ensure_pc_hostname() {
	local h
	h="$(uci -q get campusguard.main.pc_hostname)"
	if [ -z "$h" ]; then
		local r
		r="$(tr -dc 'A-Z0-9' </dev/urandom | head -c 8)"
		[ -n "$r" ] || r="A1B2C3D4"
		h="LAPTOP-${r}"
		uci set campusguard.main.pc_hostname="$h"
		uci commit campusguard
	fi
	printf '%s' "$h"
}

cg_apply_dhcp_profile() {
	local iface="$1"
	local profile="$2"
	local proto changed=0

	proto="$(uci -q get "network.${iface}.proto")"
	[ "$proto" = "dhcp" ] || return 0

	local cur_vid cur_host cur_def cur_cr cur_req cur_cid
	cur_vid="$(uci -q get "network.${iface}.vendorid")"
	cur_host="$(uci -q get "network.${iface}.hostname")"
	cur_def="$(uci -q get "network.${iface}.defaultreqopts")"
	cur_cr="$(uci -q get "network.${iface}.classlessroute")"
	cur_req="$(uci -q get "network.${iface}.reqopts")"
	cur_cid="$(uci -q get "network.${iface}.sendclientid")"

	case "$profile" in
		windows)
			local tgt_host tgt_vid tgt_req
			tgt_host="$(cg_ensure_pc_hostname)"
			tgt_vid="MSFT 5.0"
			tgt_req="1 3 6 15 31 33 43 44 46 47 119 121 249 252"

			if [ "$cur_vid" != "$tgt_vid" ] || [ "$cur_host" != "$tgt_host" ] || \
			   [ "$cur_def" != "0" ] || [ "$cur_cr" != "0" ] || \
			   [ "$cur_req" != "$tgt_req" ] || [ "$cur_cid" != "hardware" ]; then
				uci set "network.${iface}.hostname=${tgt_host}"
				uci set "network.${iface}.vendorid=${tgt_vid}"
				uci set "network.${iface}.sendclientid=hardware"
				uci set "network.${iface}.defaultreqopts=0"
				uci set "network.${iface}.classlessroute=0"
				uci set "network.${iface}.reqopts=${tgt_req}"
				changed=1
			fi
			;;
		android)
			local tgt_host tgt_vid tgt_req
			tgt_host="$(uci -q get campusguard.main.mb_hostname)"
			[ -n "$tgt_host" ] || tgt_host="Xiaomi-15"
			tgt_vid="android-dhcp-16"
			tgt_req="1 3 6 15 26 28 33 51 58 59 43 114 108 121"

			if [ "$cur_vid" != "$tgt_vid" ] || [ "$cur_host" != "$tgt_host" ] || \
			   [ "$cur_def" != "0" ] || [ "$cur_cr" != "0" ] || \
			   [ "$cur_req" != "$tgt_req" ] || [ "$cur_cid" != "hardware" ]; then
				uci set "network.${iface}.hostname=${tgt_host}"
				uci set "network.${iface}.vendorid=${tgt_vid}"
				uci set "network.${iface}.sendclientid=hardware"
				uci set "network.${iface}.defaultreqopts=0"
				uci set "network.${iface}.classlessroute=0"
				uci set "network.${iface}.reqopts=${tgt_req}"
				changed=1
			fi
			;;
		none|*)
			if [ -n "$cur_vid" ] || [ -n "$cur_req" ] || [ "$cur_def" = "0" ] || [ "$cur_cr" = "0" ] || [ -n "$cur_host" ]; then
				uci -q delete "network.${iface}.hostname"
				uci -q delete "network.${iface}.vendorid"
				uci -q delete "network.${iface}.reqopts"
				uci -q delete "network.${iface}.defaultreqopts"
				uci -q delete "network.${iface}.classlessroute"
				uci -q delete "network.${iface}.sendclientid"
				changed=1
			fi
			;;
	esac

	if [ "$changed" -eq 1 ]; then
		uci commit network
		ifup "$iface" >/dev/null 2>&1 &
	fi
}
