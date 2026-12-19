#!/bin/sh
# SPDX-License-Identifier: MIT
# MiniEAP Extensible 802.1X Runner (Ruijie V3/V4 + Standard/H3C)

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ca_init_runtime
LOG="/tmp/campusauth/minieap.log"

log_msg() {
	printf '%s [minieap] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

ca_start_log_trimmer "$LOG"
trap '[ -n "${CA_TRIM_PID:-}" ] && kill "$CA_TRIM_PID" 2>/dev/null || true' EXIT

config_load campusauth
config_get username minieap username ""
config_get password minieap password ""
config_get iface minieap iface "wan"
config_get module minieap module "rjv3"
config_get max_fail minieap max_fail "3"
config_get max_retries minieap max_retries "3"
config_get heartbeat minieap heartbeat "60"
config_get stage_timeout minieap stage_timeout "5"
config_get dhcp_type minieap dhcp_type "1"
config_get extra_args minieap extra_args ""

[ -n "$username" ] || { log_msg "ERROR: username is empty"; exit 1; }

while true; do
	network_flush_cache
	nic=""
	network_get_physdev nic "$iface"
	[ -n "$nic" ] || network_get_device nic "$iface"
	[ -n "$nic" ] || nic="$(uci -q get "network.${iface}.device")"
	if [ -z "$nic" ] || [ ! -e "/sys/class/net/$nic" ]; then
		log_msg "Waiting for interface ${iface}..."
		sleep 2
		continue
	fi

	log_msg "Starting minieap on ${nic} (module=${module}, dhcp_type=${dhcp_type})"
	( sleep 5; pidof minieap >/dev/null 2>&1 && touch /tmp/campusauth/8021x_ok ) &
	# shellcheck disable=SC2086
	minieap -u "$username" -p "$password" -n "$nic" \
		--module "$module" \
		--max-fail "$max_fail" \
		--max-retries "$max_retries" \
		--heartbeat "$heartbeat" \
		--stage-timeout "$stage_timeout" \
		--dhcp-type "$dhcp_type" \
		--dhcp-script "/usr/bin/renewip ${iface}" \
		$extra_args >> "$LOG" 2>&1 || true
	rm -f /tmp/campusauth/8021x_ok
	log_msg "minieap exited; retrying in 10s..."
	sleep 10
done
