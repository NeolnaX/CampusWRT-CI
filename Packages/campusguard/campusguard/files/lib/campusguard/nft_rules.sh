#!/bin/sh
# SPDX-License-Identifier: MIT
# Pure nftables (fw4-native) ruleset generator for CampusGuard
# All rules live atomically inside 'table inet campusguard'.

. /lib/functions.sh
. /lib/functions/network.sh

CG_NFT_FILE="/tmp/campusguard/rules.nft"
CG_NFT_SPEC="/tmp/campusguard/rules.spec"
CG_DHCP_DB="/tmp/campusguard/dhcp_clients.tsv"

cg_enforce_flow_offload_safety() {
	local mode="${1:-strict}"
	# In passthrough (or legacy '0') mode, leave system firewall flow_offloading untouched
	case "$mode" in
		0|passthrough) return 0 ;;
	esac

	# For strict / selective_hw / selective_sw: disable global fw4 flow_offloading so fw4
	# does not blindly offload HTTP / unverified flows around eBPF & UARF. Upstream PPE
	# switchdev, PPE tc SQM, and nss-wifi-drv remain active; selective_* modes create a
	# controlled nftables flowtable inside table inet campusguard.
	local cur_sw cur_hw changed=0
	cur_sw="$(uci -q get firewall.@defaults[0].flow_offloading)"
	cur_hw="$(uci -q get firewall.@defaults[0].flow_offloading_hw)"

	if [ "$cur_sw" = "1" ]; then
		uci set firewall.@defaults[0].flow_offloading='0'
		changed=1
	fi
	if [ "$cur_hw" = "1" ]; then
		uci set firewall.@defaults[0].flow_offloading_hw='0'
		changed=1
	fi
	if [ "$changed" -eq 1 ]; then
		uci commit firewall
		/etc/init.d/firewall reload >/dev/null 2>&1 || true
	fi

	# Also remove bridge fw4 flow_offload rules so nf_conntrack_bridge / nss-wifi bridge
	# offload never drops IPv6 NFQUEUE packets or bypasses LAN ingress eBPF
	local br_handles br_h
	br_handles="$(nft -a list chain bridge fw4 flow_offload 2>/dev/null | awk '/flow (add|offload) @/ {print $NF}')"
	for br_h in $br_handles; do
		nft delete rule bridge fw4 flow_offload handle "$br_h" 2>/dev/null || true
	done

	# Stop legacy vendor qca-nss-ecm if present (upstream qca_ppe uses nftables flowtable instead)
	if [ -x /etc/init.d/qca-nss-ecm ]; then
		/etc/init.d/qca-nss-ecm stop >/dev/null 2>&1 || true
	fi
}

cg_clear_nft_rules() {
	nft delete table inet campusguard 2>/dev/null || true
	rm -f "$CG_NFT_FILE" "$CG_NFT_SPEC"
}

cg_apply_nft_rules() {
	local mode="$1"
	local ttl_enabled="$2"
	local ttl_value="$3"
	local tracert="$4"
	local dscp_zero="$5"
	local icmp_filter="$6"
	local dns_hijack="$7"
	local dns_block_tcp53="$8"
	local ntp_hijack="$9"
	local block_quic="${10}"
	local ipv6_guard="${11}"
	local wan_pc_iface="${12}"
	local wan_mb_iface="${13}"
	local pc_ttl_thresh="${14}"
	local ua_enabled="${15:-1}"
	local pc_q_spec="${16:-10010-10013}"
	local mb_q_spec="${17:-10020-10021}"
	local dhcp_classify="${18:-1}"
	local per_packet_l3="${19:-1}"
	local desync_inject="${20:-0}"
	local uarf_active="${21:-1}"
	local dpi_split="${22:-1}"
	local icmp_drop_low_ttl="${23:-0}"
	local desync_reorder="${24:-0}"
	local flow_offload_mode="${25:-strict}"
	local flow_offload_min_bytes="${26:-524288}"
	local block_httpdns="${27:-smart}"
	case "$block_httpdns" in
		strict|2) block_httpdns="strict" ;;
		0|off|false|no) block_httpdns="0" ;;
		*) block_httpdns="smart" ;;
	esac
	local ipv6_nat66="${28:-0}"
	local block_stun="${29:-0}"
	local nfq_fail_open="${30:-1}"
	case "$flow_offload_min_bytes" in ''|*[!0-9]*) flow_offload_min_bytes=524288 ;; esac

	local q_bypass=" bypass"
	[ "$nfq_fail_open" = "0" ] && q_bypass=""

	# Helper to format multi-queue nftables expression with 4-tuple symhash (prevents single-core pin on single proxy/CDN IP
	# while preserving strict per-TCP-connection FIFO ordering for uarf-core's streaming DFA).
	_cg_nfq_expr() {
		local spec="$1"
		local bypass_flag="$2"
		local flags_kw=""
		[ -n "$bypass_flag" ] && flags_kw=" flags bypass"
		case "$spec" in
			*-*)
				local q_lo="${spec%-*}" q_hi="${spec#*-}" q_cnt
				q_cnt=$(( q_hi - q_lo + 1 ))
				if [ "$q_cnt" -gt 1 ]; then
					printf 'queue%s to symhash mod %s offset %s' "$flags_kw" "$q_cnt" "$q_lo"
				else
					printf 'queue num %s%s' "$q_lo" "$bypass_flag"
				fi
				;;
			*)
				printf 'queue num %s%s' "$spec" "$bypass_flag"
				;;
		esac
	}

	local pc_q_expr mb_q_expr
	pc_q_expr="$(_cg_nfq_expr "$pc_q_spec" "$q_bypass")"
	mb_q_expr="$(_cg_nfq_expr "$mb_q_spec" "$q_bypass")"

	network_flush_cache
	local lan_dev lan_ip lan_net wan_pc_dev wan_mb_dev wan_pc_ip wan_mb_ip
	network_get_device lan_dev lan
	[ -n "$lan_dev" ] || lan_dev="br-lan"
	network_get_ipaddr lan_ip lan
	[ -n "$lan_ip" ] || lan_ip="$(uci -q get network.lan.ipaddr)"
	lan_net="$(ip -4 route show dev "$lan_dev" proto kernel scope link 2>/dev/null | awk '{print $1; exit}')"

	local lan_in_expr="\"$lan_dev\""
	local non_wan_out="{ \"lo\", \"$lan_dev\", \"singtun*\", \"tun*\", \"utun*\", \"wg*\", \"Meta\" }"
	local pppoe_srv_en="0"
	if [ "$(uci -q get campusauth.pppoe_srv.enabled)" = "1" ]; then
		pppoe_srv_en="1"
		lan_in_expr="{ \"$lan_dev\", \"ppp0\", \"ppp1\", \"ppp2\", \"ppp3\", \"ppp4\", \"ppp5\", \"ppp6\", \"ppp7\" }"
		non_wan_out="{ \"lo\", \"$lan_dev\", \"ppp0\", \"ppp1\", \"ppp2\", \"ppp3\", \"ppp4\", \"ppp5\", \"ppp6\", \"ppp7\", \"singtun*\", \"tun*\", \"utun*\", \"wg*\", \"Meta\" }"
	fi
	local homeproxy_en="0"
	if [ -x /etc/init.d/homeproxy ] && [ "$(uci -q get homeproxy.config.enabled 2>/dev/null || echo 0)" = "1" ]; then
		homeproxy_en="1"
	fi
	local mwan_active="0"
	if [ "$(uci -q get campusmwan.main.enabled 2>/dev/null || echo 0)" = "1" ]; then
		mwan_active="1"
	fi
	local eff_dual="0"
	if [ "$mode" = "dual_split" ] && [ "$mwan_active" != "1" ]; then
		eff_dual="1"
	fi

	network_get_device wan_pc_dev "$wan_pc_iface"
	[ -n "$wan_pc_dev" ] || wan_pc_dev="$(uci -q get "network.${wan_pc_iface}.device")"
	network_get_ipaddr wan_pc_ip "$wan_pc_iface"
	network_get_device wan_mb_dev "$wan_mb_iface"
	[ -n "$wan_mb_dev" ] || wan_mb_dev="$(uci -q get "network.${wan_mb_iface}.device")"
	network_get_ipaddr wan_mb_ip "$wan_mb_iface"

	# Collect per-client UCI policies (manual route override, ban, HttpDNS bypass, KB/s rate cap)
	local manual_pc_elems="" manual_mb_elems="" banned_ip_elems="" banned_mac_elems="" rate_limited_elems="" httpdns_bypass_elems=""
	local dhcp_pc_elems="" dhcp_mb_elems=""
	local rate_rules_file="/tmp/campusguard/rate_rules.nft.frag"
	mkdir -p /tmp/campusguard
	: > "$rate_rules_file"

	_cg_append_elem() {
		local cur="$1" val="$2"
		if [ -z "$cur" ]; then
			printf '%s' "$val"
		else
			printf '%s, %s' "$cur" "$val"
		fi
	}

	_cg_collect_client() {
		local cfg="$1"
		local c_en c_ip c_mac c_route c_ban c_hb c_dl c_ul
		config_get_bool c_en "$cfg" enabled 1
		[ "$c_en" = "1" ] || return 0
		config_get c_ip "$cfg" ip ""
		config_get c_mac "$cfg" mac ""
		config_get c_route "$cfg" route "auto"
		config_get_bool c_ban "$cfg" ban 0
		config_get_bool c_hb "$cfg" httpdns_bypass 0
		config_get c_dl "$cfg" dl_kbps 0
		config_get c_ul "$cfg" ul_kbps 0

		# Validate IPv4 format strictly before emitting nft syntax
		if [ -n "$c_ip" ] && ! printf '%s' "$c_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
			c_ip=""
		fi
		# Validate MAC format strictly
		if [ -n "$c_mac" ] && ! printf '%s' "$c_mac" | grep -qE '^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$'; then
			c_mac=""
		fi

		if [ "$c_ban" = "1" ]; then
			[ -n "$c_ip" ] && banned_ip_elems="$(_cg_append_elem "$banned_ip_elems" "$c_ip")"
			[ -n "$c_mac" ] && banned_mac_elems="$(_cg_append_elem "$banned_mac_elems" "$c_mac")"
		fi

		if [ -n "$c_ip" ]; then
			[ "$c_hb" = "1" ] && httpdns_bypass_elems="$(_cg_append_elem "$httpdns_bypass_elems" "$c_ip")"
			case "$c_route" in
				pc)     manual_pc_elems="$(_cg_append_elem "$manual_pc_elems" "$c_ip")" ;;
				mobile) manual_mb_elems="$(_cg_append_elem "$manual_mb_elems" "$c_ip")" ;;
			esac

			case "$c_dl" in
				''|*[!0-9]*) c_dl=0 ;;
			esac
			case "$c_ul" in
				''|*[!0-9]*) c_ul=0 ;;
			esac

			if [ "$c_dl" -gt 0 ]; then
				local dl_burst=$(( c_dl / 4 ))
				[ "$dl_burst" -lt 32 ] && dl_burst=32
				echo "        oifname ${lan_in_expr} ip daddr $c_ip limit rate over ${c_dl} kbytes/second burst ${dl_burst} kbytes drop" >> "$rate_rules_file"
			fi
			if [ "$c_ul" -gt 0 ]; then
				local ul_burst=$(( c_ul / 4 ))
				[ "$ul_burst" -lt 32 ] && ul_burst=32
				echo "        iifname ${lan_in_expr} ip saddr $c_ip limit rate over ${c_ul} kbytes/second burst ${ul_burst} kbytes drop" >> "$rate_rules_file"
			fi
			if [ "$c_dl" -gt 0 ] || [ "$c_ul" -gt 0 ]; then
				rate_limited_elems="$(_cg_append_elem "$rate_limited_elems" "$c_ip")"
			fi
		fi
	}

	config_load campusguard
	config_foreach _cg_collect_client client

	# Also exempt clients rate-limited in CampusQoS from flowtable cg_ft offload so PPE never bypasses br-lan TCX shaping.
	_cg_collect_qos_client() {
		local cfg="$1" q_en q_ip q_dl q_ul
		config_get_bool q_en "$cfg" enabled 1
		[ "$q_en" = "1" ] || return 0
		config_get q_ip "$cfg" ip ""
		config_get q_dl "$cfg" dl_kbps 0
		config_get q_ul "$cfg" ul_kbps 0
		printf '%s' "$q_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || return 0
		case "$q_dl" in ''|*[!0-9]*) q_dl=0 ;; esac
		case "$q_ul" in ''|*[!0-9]*) q_ul=0 ;; esac
		if [ "$q_dl" -gt 0 ] || [ "$q_ul" -gt 0 ]; then
			case ", $rate_limited_elems," in
				*", $q_ip,"*) ;;
				*) rate_limited_elems="$(_cg_append_elem "$rate_limited_elems" "$q_ip")" ;;
			esac
		fi
	}
	local qos_global_active="0"
	if [ -f /etc/config/campusqos ] && [ "$(uci -q get campusqos.main.enabled 2>/dev/null || echo 0)" = "1" ]; then
		local q_gdl q_gul
		q_gdl="$(uci -q get campusqos.main.dl_mbps 2>/dev/null || echo 0)"
		q_gul="$(uci -q get campusqos.main.ul_mbps 2>/dev/null || echo 0)"
		if [ "${q_gdl:-0}" != "0" ] && [ "${q_gdl:-0}" != "0.0" ]; then
			qos_global_active="1"
		elif [ "${q_gul:-0}" != "0" ] && [ "${q_gul:-0}" != "0.0" ]; then
			qos_global_active="1"
		fi
		config_load campusqos
		config_foreach _cg_collect_qos_client client
		config_load campusguard
	fi

	# Reload DHCP-learned client classifications if enabled
	if [ "$dhcp_classify" = "1" ] && [ -f "$CG_DHCP_DB" ]; then
		while IFS='	' read -r d_ip d_mac d_host d_vendor d_cls d_ts; do
			[ -n "$d_ip" ] || continue
			printf '%s' "$d_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || continue
			case "$d_cls" in
				pc)     dhcp_pc_elems="$(_cg_append_elem "$dhcp_pc_elems" "$d_ip")" ;;
				mobile) dhcp_mb_elems="$(_cg_append_elem "$dhcp_mb_elems" "$d_ip")" ;;
			esac
		done < "$CG_DHCP_DB"
	fi

	# Helper to dump live dnsmasq nftset dynamic IP elements only when ruleset actually reloads
	_cg_dump_nft_set_elems() {
		nft list set inet campusguard "$1" 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g'
	}
	local cur_game_ips="" cur_live_ips="" cur_pc_only_ips="" cur_mb_only_ips="" cur_drop_udp_ips=""

	# Collect existing LAN bridge ports & active WAN lower/netdevs for selective nftables flowtable
	# (MTK PPE & Qualcomm qca_ppe require physical/DSA ports rather than br-lan for flags offload)
	local ft_devices="" ft_count=0 ft_active=0
	if [ "$flow_offload_mode" = "selective_hw" ] || [ "$flow_offload_mode" = "selective_sw" ]; then
		_cg_add_ft_dev() {
			local d="$1"
			[ -n "$d" ] || return 0
			[ -d "/sys/class/net/$d" ] || return 0
			case "$d" in
				lo|tun*|singtun*|utun*|Meta|wg*) return 0 ;;
			esac
			case ", $ft_devices," in
				*", \"$d\","*) return 0 ;;
			esac
			if [ -z "$ft_devices" ]; then
				ft_devices="\"$d\""
			else
				ft_devices="${ft_devices}, \"$d\""
			fi
			ft_count=$((ft_count + 1))
		}

		local br_member added_br=0
		if [ -d "/sys/class/net/${lan_dev}/brif" ]; then
			for br_member in "/sys/class/net/${lan_dev}/brif/"*; do
				[ -e "$br_member" ] || continue
				_cg_add_ft_dev "$(basename "$br_member")"
				added_br=1
			done
		fi
		[ "$added_br" -eq 0 ] && _cg_add_ft_dev "$lan_dev"

		_cg_add_wan_ft_dev() {
			local w_iface="$1" w_dev="$2" w_lower=""
			[ -n "$w_dev" ] || return 0
			case "$w_dev" in
				pppoe-*)
					w_lower="$(uci -q get "network.${w_iface}.device")"
					[ -n "$w_lower" ] && _cg_add_ft_dev "$w_lower"
					[ "$flow_offload_mode" = "selective_sw" ] && _cg_add_ft_dev "$w_dev"
					;;
				*)
					_cg_add_ft_dev "$w_dev"
					;;
			esac
		}
		_cg_add_wan_ft_dev "$wan_pc_iface" "$wan_pc_dev"
		[ "$mode" = "dual_split" ] && _cg_add_wan_ft_dev "$wan_mb_iface" "$wan_mb_dev"
		# Include all active CampusMWAN WAN & Multi-Dial macvlan devices (and their lower physical device)
		# so selective_sw / selective_hw flowtable seamlessly offloads multi-WAN established flows.
		if [ "$mwan_active" = "1" ] && [ -f /etc/config/campusmwan ]; then
			_cg_collect_mwan_ft() {
				local sec="$1" w_en w_dev w_iface
				config_get_bool w_en "$sec" enabled 1
				[ "$w_en" = "1" ] || return 0
				config_get w_dev "$sec" device ""
				if [ -z "$w_dev" ]; then
					config_get w_iface "$sec" interface "$sec"
					network_get_device w_dev "$w_iface"
					[ -n "$w_dev" ] || w_dev="$(uci -q get "network.${w_iface}.device")"
				fi
				[ -n "$w_dev" ] || return 0
				_cg_add_ft_dev "$w_dev"
				if [ -L "/sys/class/net/${w_dev}/lower_"* ] 2>/dev/null; then
					local llink
					for llink in "/sys/class/net/${w_dev}/lower_"*; do
						[ -e "$llink" ] || continue
						_cg_add_ft_dev "$(basename "$(readlink -f "$llink")")"
					done
				fi
			}
			config_load campusmwan
			config_foreach _cg_collect_mwan_ft interface
			config_load campusguard
		fi
		[ "$ft_count" -ge 2 ] && ft_active=1
	fi

	_cg_emit_nft_ruleset() {
		local with_dyn="${1:-0}"
		local use_ft="${2:-$ft_active}"
		local use_hw_ft="${3:-0}"
		[ "$flow_offload_mode" = "selective_hw" ] && [ "$3" = "" ] && use_hw_ft=1

		echo "table inet campusguard {"

		if [ "$use_ft" = "1" ]; then
			echo "    flowtable cg_ft {"
			echo "        hook ingress priority filter;"
			echo "        devices = { $ft_devices };"
			[ "$use_hw_ft" = "1" ] && echo "        flags offload;"
			echo "    }"
		fi

		echo "    set dhcp_pc_ips {"
		echo "        type ipv4_addr"
		[ -n "$dhcp_pc_elems" ] && echo "        elements = { $dhcp_pc_elems }"
		echo "    }"
		echo "    set dhcp_mb_ips {"
		echo "        type ipv4_addr"
		[ -n "$dhcp_mb_elems" ] && echo "        elements = { $dhcp_mb_elems }"
		echo "    }"
		echo "    set manual_pc_ips {"
		echo "        type ipv4_addr"
		[ -n "$manual_pc_elems" ] && echo "        elements = { $manual_pc_elems }"
		echo "    }"
		echo "    set manual_mb_ips {"
		echo "        type ipv4_addr"
		[ -n "$manual_mb_elems" ] && echo "        elements = { $manual_mb_elems }"
		echo "    }"
		echo "    set banned_ips {"
		echo "        type ipv4_addr"
		[ -n "$banned_ip_elems" ] && echo "        elements = { $banned_ip_elems }"
		echo "    }"
		echo "    set banned_macs {"
		echo "        type ether_addr"
		[ -n "$banned_mac_elems" ] && echo "        elements = { $banned_mac_elems }"
		echo "    }"
		echo "    set rate_limited_ips {"
		echo "        type ipv4_addr"
		[ -n "$rate_limited_elems" ] && echo "        elements = { $rate_limited_elems }"
		echo "    }"
		echo "    set httpdns_bypass_ips {"
		echo "        type ipv4_addr"
		[ -n "$httpdns_bypass_elems" ] && echo "        elements = { $httpdns_bypass_elems }"
		echo "    }"
		# Dynamic dnsmasq nftset sets for DPI-style traffic classification (mirrors dpimark.ko)
		echo "    set game_cdn_ips {"
		echo "        type ipv4_addr"
		echo "        flags timeout"
		echo "        timeout 24h"
		[ "$with_dyn" = "1" ] && [ -n "$cur_game_ips" ] && echo "        elements = { $cur_game_ips }"
		echo "    }"
		echo "    set live_cdn_ips {"
		echo "        type ipv4_addr"
		echo "        flags timeout"
		echo "        timeout 24h"
		[ "$with_dyn" = "1" ] && [ -n "$cur_live_ips" ] && echo "        elements = { $cur_live_ips }"
		echo "    }"
		echo "    set pc_only_ips {"
		echo "        type ipv4_addr"
		echo "        flags timeout"
		echo "        timeout 24h"
		[ "$with_dyn" = "1" ] && [ -n "$cur_pc_only_ips" ] && echo "        elements = { $cur_pc_only_ips }"
		echo "    }"
		echo "    set mobile_only_ips {"
		echo "        type ipv4_addr"
		echo "        flags timeout"
		echo "        timeout 24h"
		[ "$with_dyn" = "1" ] && [ -n "$cur_mb_only_ips" ] && echo "        elements = { $cur_mb_only_ips }"
		echo "    }"
		echo "    set dpi_drop_udp_ips {"
		echo "        type ipv4_addr"
		echo "        flags timeout"
		echo "        timeout 24h"
		[ "$with_dyn" = "1" ] && [ -n "$cur_drop_udp_ips" ] && echo "        elements = { $cur_drop_udp_ips }"
		echo "    }"

		# 1. Early PREROUTING ban + classification (BEFORE routing & dstnat)
		# Prune empty ban rules on hot path; sets remain declared and reload populates rules when banned.
		if [ -n "$banned_ip_elems" ] || [ -n "$banned_mac_elems" ] || [ "$eff_dual" = "1" ]; then
			echo "    chain prerouting_classify {"
			echo "        type filter hook prerouting priority mangle - 10; policy accept;"
			[ -n "$banned_ip_elems" ] && echo "        iifname ${lan_in_expr} ip daddr != { ${lan_ip:-192.168.100.1}, 255.255.255.255 } ip saddr @banned_ips drop"
			if [ -n "$banned_mac_elems" ]; then
				echo "        iifname ${lan_in_expr} meta iiftype ether ip daddr != { ${lan_ip:-192.168.100.1}, 255.255.255.255 } ether saddr @banned_macs drop"
				echo "        iifname ${lan_in_expr} meta iiftype ether ip6 daddr != { fe80::/10, ff02::/16 } ether saddr @banned_macs drop"
			fi
			if [ "$eff_dual" = "1" ]; then
				echo "        iifname != ${lan_in_expr} return"
				echo "        ip daddr { 0.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } return"
				[ -n "$lan_net" ] && echo "        ip daddr $lan_net return"
				[ -n "$lan_ip" ] && echo "        ip daddr $lan_ip return"
				[ -n "$manual_pc_elems" ] && echo "        ct mark & 0xf0000000 == 0 ip saddr @manual_pc_ips ct mark set ct mark & 0x0fffffff | 0x10000000"
				[ -n "$manual_mb_elems" ] && echo "        ct mark & 0xf0000000 == 0 ip saddr @manual_mb_ips ct mark set ct mark & 0x0fffffff | 0x20000000"
				if [ "$dpi_split" = "1" ]; then
					echo "        ct mark & 0xf0000000 == 0 ip daddr @pc_only_ips ct mark set ct mark & 0x0fffffff | 0x10000000"
					echo "        ct mark & 0xf0000000 == 0 ip daddr @mobile_only_ips ct mark set ct mark & 0x0fffffff | 0x20000000"
				fi
				if [ "$dhcp_classify" = "1" ]; then
					echo "        ct mark & 0xf0000000 == 0 ip saddr @dhcp_pc_ips ct mark set ct mark & 0x0fffffff | 0x10000000"
					echo "        ct mark & 0xf0000000 == 0 ip saddr @dhcp_mb_ips ct mark set ct mark & 0x0fffffff | 0x20000000"
				fi
				echo "        ct mark & 0xf0000000 == 0 ip ttl <= $pc_ttl_thresh ct mark set ct mark & 0x0fffffff | 0x20000000"
				echo "        ct mark & 0xf0000000 == 0 ip ttl > $pc_ttl_thresh ct mark set ct mark & 0x0fffffff | 0x10000000"
				if [ "$ipv6_guard" = "0" ]; then
					echo "        ct mark & 0xf0000000 == 0 ip6 daddr != { ::1/128, fc00::/7, fe80::/10, ff00::/8 } ip6 hoplimit <= $pc_ttl_thresh ct mark set ct mark & 0x0fffffff | 0x20000000"
					echo "        ct mark & 0xf0000000 == 0 ip6 daddr != { ::1/128, fc00::/7, fe80::/10, ff00::/8 } ip6 hoplimit > $pc_ttl_thresh ct mark set ct mark & 0x0fffffff | 0x10000000"
				fi
				echo "        meta mark set meta mark & 0x0fffffff | ct mark & 0xf0000000"
			fi
			echo "    }"
		fi

		# 2. NAT PREROUTING: DNS & NTP hijack (no TCP proxy REDIRECT needed — UARF operates via NFQUEUE!)
		echo "    chain prerouting_nat {"
		echo "        type nat hook prerouting priority dstnat - 30; policy accept;"
		if [ "$dns_hijack" = "1" ]; then
			echo "        iifname ${lan_in_expr} udp dport 53 redirect to :53"
		fi
		if [ "$dns_block_tcp53" = "1" ]; then
			# Intercept external plaintext TCP/53 (DoT/853 is handled cleanly in forward_guard under strict mode)
			echo "        iifname ${lan_in_expr} tcp dport 53 redirect to :53"
		fi
		if [ "$ntp_hijack" = "1" ]; then
			echo "        iifname ${lan_in_expr} udp dport 123 redirect to :123"
		fi
		echo "    }"

		if [ "$ipv6_guard" = "0" ] && [ "$ipv6_nat66" = "1" ]; then
			echo "    chain postrouting_nat66 {"
			echo "        type nat hook postrouting priority srcnat; policy accept;"
			echo "        iifname ${lan_in_expr} oifname != ${non_wan_out} ip6 daddr != { ::1/128, fc00::/7, fe80::/10, ff00::/8 } counter masquerade comment \"cg_nat66\""
			echo "        ip6 saddr fc00::/7 oifname != ${non_wan_out} ip6 daddr != { ::1/128, fc00::/7, fe80::/10, ff00::/8 } counter masquerade comment \"cg_nat66_ula\""
			echo "    }"
		fi

		# 3. INPUT guard: force LAN DNS onto UDP/53 -> local dnsmasq/DoH
		echo "    chain input_guard {"
		echo "        type filter hook input priority filter - 5; policy accept;"
		if [ "$dns_block_tcp53" = "1" ]; then
			echo "        iifname ${lan_in_expr} tcp dport 53 reject with tcp reset"
		fi
		echo "    }"

		# 4. FORWARD guard: Hot-path structured so 99% established packets short-circuit early
		echo "    chain forward_guard {"
		echo "        type filter hook forward priority filter - 5; policy accept;"
		# Honor PortalRelay per-client bypass mark (set in campusauth_relay at filter - 10)
		echo "        meta mark & 0x000fffff == 0x200cf return"
		if [ -n "$banned_ip_elems" ]; then
			echo "        iifname ${lan_in_expr} ip saddr @banned_ips counter drop comment \"cg_ban\""
			echo "        oifname ${lan_in_expr} ip daddr @banned_ips counter drop comment \"cg_ban\""
		fi
		if [ -n "$banned_mac_elems" ]; then
			echo "        iifname ${lan_in_expr} meta iiftype ether ether saddr @banned_macs counter drop comment \"cg_ban\""
		fi
		if [ -s "$rate_rules_file" ]; then
			cat "$rate_rules_file"
		fi
		# Live-streaming CDN mark is only needed when CampusQoS global shaping is active
		if [ "$dpi_split" = "1" ] && [ "$qos_global_active" = "1" ]; then
			echo "        oifname ${lan_in_expr} ip saddr @live_cdn_ips counter meta mark set meta mark | 0x01000000 comment \"cg_live_cdn\""
			echo "        iifname ${lan_in_expr} ip daddr @live_cdn_ips counter meta mark set meta mark | 0x01000000 comment \"cg_live_cdn\""
		fi
		# Selective Hardware/Software Flow Offload BEFORE established fast-return so verified elephant flows enter cg_ft
		if [ "$use_ft" = "1" ] && [ "$qos_global_active" != "1" ]; then
			local ft_rl="" ft_bytes="" ft_tcp_cond=""
			[ -n "$rate_limited_elems" ] && ft_rl="ip saddr != @rate_limited_ips ip daddr != @rate_limited_ips "
			[ "$flow_offload_min_bytes" -gt 0 ] && ft_bytes="ct bytes > ${flow_offload_min_bytes} "
			if [ "$uarf_active" = "1" ] && { [ "$ua_enabled" = "1" ] || [ "$desync_reorder" = "1" ] || [ "$desync_inject" = "1" ]; }; then
				ft_tcp_cond="ct mark & 0x03ffffff == 43 "
			fi
			local ft_base="iifname \"$lan_dev\" oifname != ${non_wan_out} ip daddr != { 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 198.18.0.0/15, 224.0.0.0/4, 255.255.255.255 } ${ft_rl}ct state established"
			if [ "$eff_dual" = "1" ] && [ "$ttl_enabled" = "1" ]; then
				if [ "$dpi_split" = "1" ]; then
					echo "        ${ft_base} meta l4proto { tcp, udp } ip daddr @game_cdn_ips ct mark & 0xf0000000 == 0x10000000 ip ttl > ${pc_ttl_thresh} counter flow add @cg_ft"
					echo "        ${ft_base} meta l4proto { tcp, udp } ip daddr @game_cdn_ips ct mark & 0xf0000000 == 0x20000000 ip ttl <= ${pc_ttl_thresh} counter flow add @cg_ft"
				fi
				echo "        ${ft_base} meta l4proto tcp ${ft_tcp_cond}${ft_bytes}ct mark & 0xf0000000 == 0x10000000 ip ttl > ${pc_ttl_thresh} counter flow add @cg_ft"
				echo "        ${ft_base} meta l4proto tcp ${ft_tcp_cond}${ft_bytes}ct mark & 0xf0000000 == 0x20000000 ip ttl <= ${pc_ttl_thresh} counter flow add @cg_ft"
				if [ "$per_packet_l3" = "0" ] && [ "$desync_reorder" = "0" ]; then
					echo "        ${ft_base} tcp dport 443 ${ft_bytes}ct mark & 0xf0000000 == 0x10000000 ip ttl > ${pc_ttl_thresh} counter flow add @cg_ft"
					echo "        ${ft_base} tcp dport 443 ${ft_bytes}ct mark & 0xf0000000 == 0x20000000 ip ttl <= ${pc_ttl_thresh} counter flow add @cg_ft"
				fi
				if [ "$per_packet_l3" = "0" ]; then
					echo "        ${ft_base} meta l4proto udp ${ft_bytes}ct mark & 0xf0000000 == 0x10000000 ip ttl > ${pc_ttl_thresh} counter flow add @cg_ft"
					echo "        ${ft_base} meta l4proto udp ${ft_bytes}ct mark & 0xf0000000 == 0x20000000 ip ttl <= ${pc_ttl_thresh} counter flow add @cg_ft"
				fi
			else
				local ft_ttl=""
				if [ "$ttl_enabled" = "1" ]; then
					if [ "$mode" = "single_mb" ]; then
						ft_ttl="ip ttl <= ${pc_ttl_thresh} "
					else
						ft_ttl="ip ttl > ${pc_ttl_thresh} "
					fi
				fi
				if [ "$dpi_split" = "1" ]; then
					echo "        ${ft_base} meta l4proto { tcp, udp } ip daddr @game_cdn_ips ${ft_ttl}counter flow add @cg_ft"
				fi
				echo "        ${ft_base} meta l4proto tcp ${ft_tcp_cond}${ft_bytes}${ft_ttl}counter flow add @cg_ft"
				if [ "$per_packet_l3" = "0" ] && [ "$desync_reorder" = "0" ]; then
					echo "        ${ft_base} tcp dport 443 ${ft_bytes}${ft_ttl}counter flow add @cg_ft"
				fi
				if [ "$per_packet_l3" = "0" ]; then
					echo "        ${ft_base} meta l4proto udp ${ft_bytes}${ft_ttl}counter flow add @cg_ft"
				fi
			fi
		fi
		# Hot-path short-circuit: 99%+ established TCP/UDP flows skip all new-connection guard rules below!
		echo "        meta l4proto { tcp, udp } ct state established accept"
		if [ "$block_quic" = "1" ]; then
			echo "        iifname ${lan_in_expr} udp dport 443 counter reject comment \"cg_quic\""
		fi
		if [ "$block_stun" = "1" ]; then
			echo "        iifname ${lan_in_expr} udp dport { 3478, 3479, 5349, 19302 } counter reject comment \"cg_stun\""
		fi
		if [ "$dpi_split" = "1" ]; then
			echo "        iifname ${lan_in_expr} meta l4proto udp ip daddr @dpi_drop_udp_ips counter drop comment \"cg_dpi_udp\""
		fi
		if [ "$dns_block_tcp53" = "1" ]; then
			echo "        iifname ${lan_in_expr} tcp dport 53 counter reject with tcp reset comment \"cg_dns_tcp\""
		fi
		if [ "$block_httpdns" = "smart" ]; then
			# Smart layered mode (default):
			# 1) Block proprietary App HTTP-DNS SDK endpoints (Aliyun EMAS & Tencent HTTPDNS) on 80/443
			local app_httpdns_ips="{ 182.254.116.116, 182.254.116.117, 203.107.1.1, 203.107.1.33, 203.107.1.34 }"
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips tcp dport { 80, 443 } ip daddr ${app_httpdns_ips} counter reject with tcp reset comment \"cg_httpdns\""
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips udp dport 443 ip daddr ${app_httpdns_ips} counter reject comment \"cg_httpdns\""
			# 2) Block plaintext port-80 HTTP-DNS on public DNS IPs while ALLOWING standard encrypted DoH (443) & DoT/DoQ (853)
			#    so desktop/mobile proxy clients (Bettbox/Clash/Mihomo/Sing-Box) resolve domestic sites cleanly out-of-the-box.
			local plain_httpdns_ips="{ 1.12.12.12, 119.28.28.28, 119.29.29.29, 120.53.53.53, 180.76.76.200, 223.5.5.5, 223.6.6.6 }"
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips tcp dport 80 ip daddr ${plain_httpdns_ips} counter reject with tcp reset comment \"cg_httpdns\""
		elif [ "$block_httpdns" = "strict" ]; then
			# Strict mode: also reject all client DoT/DoQ (853) and direct-IP public DoH (443) unless client is in @httpdns_bypass_ips
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips tcp dport 853 counter reject with tcp reset comment \"cg_dns_tcp\""
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips udp dport 853 counter reject comment \"cg_dns_tcp\""
			local httpdns_ips="{ 1.0.0.1, 1.1.1.1, 1.12.12.12, 8.8.4.4, 8.8.8.8, 9.9.9.9, 119.28.28.28, 119.29.29.29, 120.53.53.53, 180.76.76.200, 182.254.116.116, 182.254.116.117, 203.107.1.1, 203.107.1.33, 203.107.1.34, 223.5.5.5, 223.6.6.6 }"
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips tcp dport { 80, 443 } ip daddr ${httpdns_ips} counter reject with tcp reset comment \"cg_httpdns\""
			echo "        iifname ${lan_in_expr} ip saddr != @httpdns_bypass_ips udp dport 443 ip daddr ${httpdns_ips} counter reject comment \"cg_httpdns\""
			if [ "$ipv6_guard" = "0" ]; then
				local httpdns_ip6s="{ 2001:4860:4860::8888, 2001:4860:4860::8844, 2606:4700:4700::1111, 2606:4700:4700::1001, 2620:fe::fe, 2400:3200::1, 2400:3200:baba::1, 2402:4e00::, 240c::6666 }"
				echo "        iifname ${lan_in_expr} tcp dport { 80, 443 } ip6 daddr ${httpdns_ip6s} counter reject with tcp reset comment \"cg_httpdns\""
				echo "        iifname ${lan_in_expr} udp dport 443 ip6 daddr ${httpdns_ip6s} counter reject with icmpv6 admin-prohibited comment \"cg_httpdns\""
			fi
		fi
		if [ "$ipv6_guard" = "1" ]; then
			echo "        iifname ${lan_in_expr} meta nfproto ipv6 counter reject with icmpv6 admin-prohibited comment \"cg_ipv6\""
		fi
		if [ "$icmp_filter" = "1" ]; then
			echo "        oifname != ${non_wan_out} icmp type destination-unreachable icmp code frag-needed accept"
			echo "        oifname != ${non_wan_out} icmp type { destination-unreachable, redirect } counter drop comment \"cg_icmp\""
			[ "$ipv6_guard" = "0" ] && echo "        oifname != ${non_wan_out} icmpv6 type { nd-redirect, destination-unreachable } counter drop comment \"cg_icmp6\""
		fi
		if [ "$icmp_drop_low_ttl" = "1" ]; then
			echo "        iifname ${lan_in_expr} icmp type echo-request ip ttl < 70 counter drop comment \"cg_icmp\""
		fi
		echo "    }"

		# 5. OUTPUT guard: suppress router ICMP redirect/unreachable leaks & router-originated STUN probes
		echo "    chain output_guard {"
		echo "        type filter hook output priority filter - 5; policy accept;"
		if [ "$block_stun" = "1" ]; then
			echo "        oifname != ${non_wan_out} udp dport { 3478, 3479, 5349, 19302 } counter reject comment \"cg_stun\""
		fi
		if [ "$icmp_filter" = "1" ]; then
			echo "        oifname != ${non_wan_out} icmp type destination-unreachable icmp code frag-needed accept"
			echo "        oifname != ${non_wan_out} icmp type { destination-unreachable, redirect } drop"
			[ "$ipv6_guard" = "0" ] && echo "        oifname != ${non_wan_out} icmpv6 type nd-redirect drop"
		fi
		echo "    }"

		# 5.5 POSTROUTING UARF NFQUEUE dispatch (priority mangle - 5, BEFORE postrouting_mangle TTL/DSCP)
		local need_nfq=0
		if [ "$ua_enabled" = "1" ] || [ "$per_packet_l3" = "1" ] || [ "$desync_reorder" = "1" ] || [ "$desync_inject" = "1" ]; then
			need_nfq=1
		fi
		if [ "$uarf_active" = "1" ] && [ "$need_nfq" = "1" ]; then
			echo "    chain postrouting_uarf {"
			echo "        type filter hook postrouting priority mangle - 5; policy accept;"
			# Hot-path Rule #1: exit WAN->LAN download traffic (80%+ of packets) immediately when desync_inject/homeproxy off
			if [ "$desync_inject" = "0" ] && [ "$homeproxy_en" = "0" ]; then
				echo "        iifname != ${lan_in_expr} return"
			fi
			# 0x200cf (desync_inject fake low-TTL packets & PortalRelay): bypass NFQUEUE AND keep 0x200cf intact
			echo "        meta mark & 0x000fffff == 0x200cf counter return comment \"cg_desync_bypass\""
			# 0x200ce (desync_reorder real split TCP halves): skip NFQUEUE re-entry, clear 0x200ce, continue to postrouting_mangle.
			[ "$desync_reorder" = "1" ] && echo "        meta mark & 0x000fffff == 0x200ce meta mark set meta mark & 0xfff00000 counter return comment \"cg_desync_bypass\""
			# Empty TCP ACK bypass stamped by uarf-ebpf (very high hit rate on download streams!)
			echo "        meta l4proto tcp ct direction original meta mark & 0x000fffff == 0x2002e meta mark set meta mark & 0xfff00000 counter return comment \"cg_ebpf_fast\""
			# Sync eBPF TC fast-path UA marks while preserving upper 12 bits (CampusMWAN 0xfc000000 + QoS media 0x01000000)
			echo "        meta l4proto tcp ct direction original meta mark & 0x000fffff == 0x2002c ct mark set ct mark & 0xfc000000 | 44 meta mark set meta mark & 0xfff00000 counter return comment \"cg_ebpf_ua\""
			echo "        meta l4proto tcp ct direction original meta mark & 0x000fffff == 0x2002d ct mark set ct mark & 0xfc000000 | 44 meta mark set meta mark & 0xfff00000 counter return comment \"cg_ebpf_ua\""
			if [ "$desync_inject" = "1" ]; then
				echo "        ct direction reply iifname ${non_wan_out} return"
				echo "        ct direction reply ip saddr { 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 198.18.0.0/15 } return"
				echo "        ct direction reply ip6 saddr { ::1/128, fc00::/7, fe80::/10, ff00::/8 } return"
				if [ "$mode" = "dual_split" ] && [ -n "$wan_mb_dev" ]; then
					echo "        oifname ${lan_in_expr} iifname \"$wan_mb_dev\" fib saddr type != local fib daddr type != local meta l4proto tcp ct direction reply tcp flags & (syn | ack) == (syn | ack) tcp sport != 22 counter ${mb_q_expr}"
				fi
				echo "        oifname ${lan_in_expr} fib saddr type != local fib daddr type != local meta l4proto tcp ct direction reply tcp flags & (syn | ack) == (syn | ack) tcp sport != 22 counter ${pc_q_expr}"
			fi
			if [ "$homeproxy_en" = "1" ]; then
				echo "        iifname != ${lan_in_expr} meta mark & 0x000000ff != 0x64 return"
			elif [ "$desync_inject" = "1" ]; then
				echo "        iifname != ${lan_in_expr} return"
			fi
			# Heat-sorted hot exits BEFORE large private CIDR sets (saves 9-CIDR + 4-CIDR interval lookups on 95%+ TCP):
			[ "$per_packet_l3" = "0" ] && echo "        iifname \"$lan_dev\" meta l4proto tcp ct direction original ct mark & 0x03ffffff == 43 counter return comment \"cg_non_http\""
			if [ "$per_packet_l3" = "0" ] && [ "$desync_reorder" = "0" ]; then
				echo "        iifname \"$lan_dev\" meta l4proto tcp tcp dport { 443, 2099, 5222, 5223, 8393-8400 } tcp flags & (syn | ack) != syn counter return comment \"cg_enc_bypass\""
			fi
			echo "        oifname ${non_wan_out} return"
			echo "        tcp dport 22 return"
			echo "        ip daddr { 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 198.18.0.0/15, 224.0.0.0/4, 255.255.255.255 } return"
			echo "        ip6 daddr { ::1/128, fc00::/7, fe80::/10, ff00::/8 } return"
			if [ "$dpi_split" = "1" ]; then
				echo "        ip daddr @game_cdn_ips counter return comment \"cg_game_cdn\""
			fi
			if [ "$per_packet_l3" = "0" ] && [ "$pppoe_srv_en" = "1" ]; then
				echo "        iifname { \"ppp0\", \"ppp1\", \"ppp2\", \"ppp3\", \"ppp4\", \"ppp5\", \"ppp6\", \"ppp7\" } meta l4proto udp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
			fi
			if [ "$mode" = "dual_split" ]; then
				# Match actual egress WAN device (oifname) so failover_policy='fallback' traffic exiting WAN1 gets rewritten to PC UA (never leaking Android UA onto Windows WAN1)
				if [ -n "$wan_mb_dev" ]; then
					[ "$per_packet_l3" = "1" ] && echo "        meta l4proto udp ct direction original oifname \"$wan_mb_dev\" counter ${mb_q_expr} comment \"cg_nfq_mb\""
					[ "$per_packet_l3" = "1" ] && echo "        meta l4proto udp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
					echo "        meta l4proto tcp ct direction original oifname \"$wan_mb_dev\" counter ${mb_q_expr} comment \"cg_nfq_mb\""
					echo "        meta l4proto tcp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
				else
					[ "$per_packet_l3" = "1" ] && echo "        meta l4proto udp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
					echo "        meta l4proto tcp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
				fi
			else
				[ "$per_packet_l3" = "1" ] && echo "        meta l4proto udp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
				echo "        meta l4proto tcp ct direction original counter ${pc_q_expr} comment \"cg_nfq_pc\""
			fi
			echo "    }"
		fi

		# 6. POSTROUTING mangle: DSCP zeroing & per-WAN IPv4 TTL / IPv6 Hop Limit normalization
		# Keep standard wire TTL 128/64 (never emit suspicious 127/63 router-hop TTLs unless HW PPE offload is active).
		local pc_wire_ttl=128 mb_wire_ttl=64
		if [ "$use_ft" = "1" ] && [ "$use_hw_ft" = "1" ] && [ "$qos_global_active" != "1" ]; then
			pc_wire_ttl=127
			mb_wire_ttl=63
		fi
		echo "    chain postrouting_mangle {"
		echo "        type filter hook postrouting priority mangle; policy accept;"
		echo "        oifname ${non_wan_out} return"
		echo "        meta mark & 0x000fffff == 0x200cf meta mark set meta mark & 0xfff00000 return"
		if [ "$dscp_zero" = "1" ]; then
			# Guard with `!= cs0` so 99% of packets already at DSCP=0 skip payload write & L3 checksum recompute!
			echo "        ip dscp != cs0 counter ip dscp set cs0 comment \"cg_dscp\""
			[ "$ipv6_guard" = "0" ] && echo "        ip6 dscp != cs0 counter ip6 dscp set cs0 comment \"cg_dscp\""
		fi
		if [ "$ttl_enabled" = "1" ]; then
			local ttl_cond="" hop_cond=""
			if [ "$tracert" = "1" ]; then
				ttl_cond="ip ttl > 32 ip ttl < 250 "
				hop_cond="ip6 hoplimit > 4 ip6 hoplimit < 250 "
			fi
			if [ "$mode" = "dual_split" ]; then
				if [ -n "$wan_pc_dev" ]; then
					echo "        oifname \"$wan_pc_dev\" ip ttl != ${pc_wire_ttl} ${ttl_cond}counter ip ttl set ${pc_wire_ttl} comment \"cg_ttl\""
					[ "$ipv6_guard" = "0" ] && echo "        oifname \"$wan_pc_dev\" ip6 hoplimit != ${pc_wire_ttl} ${hop_cond}counter ip6 hoplimit set ${pc_wire_ttl} comment \"cg_ttl\""
				fi
				if [ -n "$wan_mb_dev" ]; then
					echo "        oifname \"$wan_mb_dev\" ip ttl != ${mb_wire_ttl} ${ttl_cond}counter ip ttl set ${mb_wire_ttl} comment \"cg_ttl\""
					[ "$ipv6_guard" = "0" ] && echo "        oifname \"$wan_mb_dev\" ip6 hoplimit != ${mb_wire_ttl} ${hop_cond}counter ip6 hoplimit set ${mb_wire_ttl} comment \"cg_ttl\""
				fi
			else
				local eff_ttl="$ttl_value"
				[ "$mode" = "single_mb" ] && [ "$eff_ttl" = "128" ] && eff_ttl="64"
				if [ "$use_ft" = "1" ] && [ "$use_hw_ft" = "1" ] && [ "$qos_global_active" != "1" ]; then
					[ "$eff_ttl" = "128" ] && eff_ttl="127"
					[ "$eff_ttl" = "64" ] && eff_ttl="63"
				fi
				echo "        ip ttl != $eff_ttl ${ttl_cond}counter ip ttl set $eff_ttl comment \"cg_ttl\""
				[ "$ipv6_guard" = "0" ] && echo "        ip6 hoplimit != $eff_ttl ${hop_cond}counter ip6 hoplimit set $eff_ttl comment \"cg_ttl\""
			fi
		fi
		echo "    }"

		echo "}"
	}

	local spec_tmp="/tmp/campusguard/rules.spec.tmp"
	local want_hw=0
	[ "$flow_offload_mode" = "selective_hw" ] && want_hw=1
	_cg_emit_nft_ruleset 0 "$ft_active" "$want_hw" > "$spec_tmp"

	# Skip table delete/reload when live table exists and static ruleset spec is unchanged
	# (avoids flushing PPE cg_ft flowtable & causing gaming micro-stutters on WAN DHCP renew)
	if nft list table inet campusguard >/dev/null 2>&1 && [ -f "$CG_NFT_SPEC" ] && cmp -s "$spec_tmp" "$CG_NFT_SPEC"; then
		rm -f "$spec_tmp"
		return 0
	fi

	if [ "$dpi_split" = "1" ] && nft list table inet campusguard >/dev/null 2>&1; then
		cur_game_ips="$(_cg_dump_nft_set_elems game_cdn_ips)"
		cur_live_ips="$(_cg_dump_nft_set_elems live_cdn_ips)"
		cur_pc_only_ips="$(_cg_dump_nft_set_elems pc_only_ips)"
		cur_mb_only_ips="$(_cg_dump_nft_set_elems mobile_only_ips)"
		cur_drop_udp_ips="$(_cg_dump_nft_set_elems dpi_drop_udp_ips)"
	fi
	_cg_emit_nft_ruleset 1 "$ft_active" "$want_hw" > "$CG_NFT_FILE"

	local load_ok=0
	nft delete table inet campusguard 2>/dev/null || true
	if nft -f "$CG_NFT_FILE" 2>/dev/null; then
		load_ok=1
	elif [ "$ft_active" = "1" ] && [ "$flow_offload_mode" = "selective_hw" ]; then
		# Driver/NIC does not support HW flags offload (e.g., virtual NIC): fall back to SW flowtable
		logger -t campusguard "HW flowtable offload unsupported on current devices ($ft_devices); falling back to SW selective flowtable"
		_cg_emit_nft_ruleset 1 1 0 > "$CG_NFT_FILE"
		nft delete table inet campusguard 2>/dev/null || true
		if nft -f "$CG_NFT_FILE" 2>/dev/null; then
			load_ok=1
		else
			logger -t campusguard "SW flowtable load failed; loading core anti-detection ruleset without flowtable (restoring strict TTL)"
			_cg_emit_nft_ruleset 1 0 0 > "$CG_NFT_FILE"
			nft delete table inet campusguard 2>/dev/null || true
			nft -f "$CG_NFT_FILE" && load_ok=1
		fi
	elif [ "$ft_active" = "1" ]; then
		logger -t campusguard "Flowtable load failed; loading core anti-detection ruleset without flowtable (restoring strict TTL)"
		_cg_emit_nft_ruleset 1 0 0 > "$CG_NFT_FILE"
		nft delete table inet campusguard 2>/dev/null || true
		nft -f "$CG_NFT_FILE" && load_ok=1
	else
		nft -f "$CG_NFT_FILE" && load_ok=1
	fi

	if [ "$load_ok" = "1" ]; then
		mv -f "$spec_tmp" "$CG_NFT_SPEC"
	else
		rm -f "$spec_tmp" "$CG_NFT_SPEC"
	fi
}
