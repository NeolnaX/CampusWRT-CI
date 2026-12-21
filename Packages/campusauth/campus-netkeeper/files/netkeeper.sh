#!/bin/sh
# SPDX-License-Identifier: MIT
# OpenWrt netifd protocol handler for Campus NetKeeper / ShanXun PPPoE

[ -x /usr/sbin/pppd ] || exit 0

[ -n "$INCLUDE_ONLY" ] || {
	. /lib/functions.sh
	. /lib/functions/network.sh
	. ../netifd-proto.sh
	init_proto "$@"
}

proto_netkeeper_init_config() {
	proto_config_add_string username
	proto_config_add_string password
	proto_config_add_string nk_province
	proto_config_add_string nk_radius
	proto_config_add_string nk_prefix
	proto_config_add_string auth_proto
	proto_config_add_boolean wait_8021x
	proto_config_add_string keepalive
	proto_config_add_int mtu
	proto_config_add_string ac
	proto_config_add_string service
	proto_config_add_string host_uniq
	proto_config_add_string pppd_options
	proto_config_add_boolean ipv6
	lasterror=1
}

proto_netkeeper_setup() {
	local config="$1"
	local iface="$2"

	local username password nk_province nk_radius nk_prefix auth_proto wait_8021x keepalive mtu ac service host_uniq pppd_options ipv6
	json_get_vars username password nk_province nk_radius nk_prefix auth_proto wait_8021x keepalive mtu ac service host_uniq pppd_options ipv6

	[ -n "$nk_province" ] || nk_province="chongqing"
	[ -n "$mtu" ] || mtu="1492"
	[ -n "$keepalive" ] || keepalive="5 30"

	local lcp_failure="${keepalive%%[, ]*}"
	local lcp_interval="${keepalive##*[, ]}"
	[ "${lcp_failure:-0}" -lt 1 ] && lcp_failure="5"
	[ "$lcp_interval" != "$keepalive" ] || lcp_interval="30"

	local extra_auth=""
	case "$auth_proto" in
		pap)  extra_auth="refuse-eap refuse-chap refuse-mschap refuse-mschap-v2" ;;
		chap) extra_auth="refuse-pap refuse-eap" ;;
		*)    extra_auth="" ;;
	esac

	# Optional cascade wait for 802.1X (MentoHUST/MiniEAP) authentication completion
	if [ "${wait_8021x:-0}" = "1" ]; then
		local waited=0
		while [ ! -f /tmp/campusauth/8021x_ok ] && [ "$waited" -lt 60 ]; do
			sleep 1
			waited=$((waited + 1))
		done
	fi

	# Store password in a 0600 tmpfs file rather than passing cleartext on pppd CLI argv
	mkdir -m 0700 -p /tmp/campusauth
	chmod 700 /tmp/campusauth 2>/dev/null || true
	local passfile="/tmp/campusauth/nk-${config}.pass"
	( umask 077 && printf '%s\n' "$password" > "$passfile" )

	# Strip dangerous pppd command/plugin directives from user-supplied pppd_options
	local safe_pppd_opts="" opt="" skip_next=0
	for opt in $pppd_options; do
		if [ "$skip_next" = "1" ]; then
			skip_next=0
			continue
		fi
		case "$opt" in
			pty|connect|disconnect|init|welcome|plugin|ip-up-script|ip-down-script|ipv6-up-script|ipv6-down-script|auth-up-script|auth-down-script|file)
				skip_next=1
				continue
				;;
			*[!A-Za-z0-9._:=+-]*)
				continue
				;;
		esac
		safe_pppd_opts="${safe_pppd_opts}${safe_pppd_opts:+ }${opt}"
	done

	proto_run_command "$config" /usr/sbin/pppd \
		nodetach ipparam "$config" \
		ifname "pppoe-$config" \
		lcp-echo-interval "$lcp_interval" lcp-echo-failure "$lcp_failure" lcp-echo-adaptive \
		nodefaultroute usepeerdns persist maxfail 0 \
		${ipv6:++ipv6} \
		user "$username" \
		ip-up-script /lib/netifd/ppp-up \
		ip-down-script /lib/netifd/ppp-down \
		mtu "$mtu" mru "$mtu" \
		noauth noaccomp nopcomp nocrtscts \
		plugin rp-pppoe.so \
		${ac:+rp_pppoe_ac "$ac"} \
		${service:+rp_pppoe_service "$service"} \
		${host_uniq:+host-uniq "$host_uniq"} \
		"nic-$iface" \
		plugin campus_netkeeper.so \
		nk_province "$nk_province" \
		nk_rawuser "$username" \
		nk_passfile "$passfile" \
		${nk_radius:+nk_radius "$nk_radius"} \
		${nk_prefix:+nk_prefix "$nk_prefix"} \
		$extra_auth $safe_pppd_opts
}

proto_netkeeper_teardown() {
	rm -f "/tmp/campusauth/nk-${1}.pass"
	proto_kill_command "$1"
}

[ -n "$INCLUDE_ONLY" ] || {
	[ -f /usr/lib/pppd/*/campus_netkeeper.so ] && add_protocol netkeeper
}
