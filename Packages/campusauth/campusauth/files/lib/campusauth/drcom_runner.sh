#!/bin/sh
# SPDX-License-Identifier: MIT
# Dr.COM (DogCom DHCP & PPPoE) Runner

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ca_init_runtime
LOG="/tmp/campusauth/dogcom.log"
TMP_CONF="/tmp/campusauth/dogcom.conf"

log_msg() {
	printf '%s [drcom] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

escape_py_str() {
	printf '%s\n' "$1" | tr -d '\r\n' | sed -e 's/\\/\\\\/g' -e "s/'/\\\\'/g"
}

write_dogcom_conf() {
	(
		umask 077
		{
			[ -n "$username" ] && printf "username='%s'\n" "$(escape_py_str "$username")"
			[ -n "$password" ] && printf "password='%s'\n" "$(escape_py_str "$password")"
			if [ -f "$conf_file" ]; then
				if [ -n "$username" ] && [ -n "$password" ]; then
					grep -vE "^[[:space:]]*(username|password)[[:space:]]*=" "$conf_file" || true
				elif [ -n "$username" ]; then
					grep -vE "^[[:space:]]*username[[:space:]]*=" "$conf_file" || true
				elif [ -n "$password" ]; then
					grep -vE "^[[:space:]]*password[[:space:]]*=" "$conf_file" || true
				else
					cat "$conf_file"
				fi
			fi
		} > "$TMP_CONF"
	)
}

DC_PID=""
cleanup() {
	[ -n "${DC_PID:-}" ] && kill "$DC_PID" 2>/dev/null || true
	[ -n "${CA_TRIM_PID:-}" ] && kill "$CA_TRIM_PID" 2>/dev/null || true
	rm -f "$TMP_CONF"
}
ca_start_log_trimmer "$LOG"
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

config_load campusauth
config_get mode drcom mode "dhcp"
config_get iface drcom iface "wan"
config_get username drcom username ""
config_get password drcom password ""
config_get conf_file drcom conf_file "/etc/campusauth/dogcom.conf"

while true; do
	if [ "$mode" = "dhcp" ]; then
		network_flush_cache
		wanip=""
		network_get_ipaddr wanip "$iface"
		if [ -z "$wanip" ]; then
			log_msg "Waiting for ${iface} IPv4 address..."
			sleep 2
			continue
		fi
		write_dogcom_conf
		log_msg "Starting dogcom in DHCP mode (iface=${iface}, ip=${wanip})"
		dogcom -m dhcp -c "$TMP_CONF" -e >> "$LOG" 2>&1 &
		DC_PID=$!
		wait "$DC_PID" || true
		DC_PID=""
	else
		write_dogcom_conf
		log_msg "Starting dogcom in PPPoE mode"
		dogcom -m pppoe -c "$TMP_CONF" -e >> "$LOG" 2>&1 &
		DC_PID=$!
		wait "$DC_PID" || true
		DC_PID=""
	fi
	log_msg "dogcom exited; retrying in 10s..."
	sleep 10
done
