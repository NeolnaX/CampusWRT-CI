#!/bin/sh
# SPDX-License-Identifier: MIT
# AnLang / AnTeng BAS (ATClient UDP 3848/3850) Runner

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ca_init_runtime
LOG="/tmp/campusauth/atclient.log"

log_msg() {
	printf '%s [atclient] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

AT_PID=""
cleanup() {
	[ -n "${AT_PID:-}" ] && kill "$AT_PID" 2>/dev/null || true
	[ -n "${CA_TRIM_PID:-}" ] && kill "$CA_TRIM_PID" 2>/dev/null || true
}
ca_start_log_trimmer "$LOG"
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

config_load campusauth
config_get iface atclient iface "wan"
config_get username atclient username ""
config_get password atclient password ""
config_get server_ip atclient server_ip ""
config_get service_type atclient service_type ""
config_get_bool auto_reconnect atclient auto_reconnect 1

[ -n "$username" ] || { log_msg "ERROR: username is empty"; exit 1; }

while true; do
	network_flush_cache
	wanip=""
	wandev=""
	network_get_ipaddr wanip "$iface"
	network_get_device wandev "$iface"
	if [ -z "$wanip" ] || [ -z "$wandev" ]; then
		log_msg "Waiting for ${iface} IPv4 & device..."
		sleep 2
		continue
	fi

	log_msg "Starting atclient on ${wandev} (ip=${wanip}, server=${server_ip:-auto}, service=${service_type:-auto})"
	atclient -u "$username" -p "$password" -d "$wandev" \
		${server_ip:+-i "$server_ip"} \
		${service_type:+-s "$service_type"} >> "$LOG" 2>&1 &
	AT_PID=$!
	wait "$AT_PID" || true
	AT_PID=""

	[ "$auto_reconnect" = "1" ] || break
	log_msg "atclient exited; retrying in 5s..."
	sleep 5
done
