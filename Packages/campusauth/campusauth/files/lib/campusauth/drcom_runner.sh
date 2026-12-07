#!/bin/sh
# SPDX-License-Identifier: MIT
# Dr.COM (DogCom DHCP & PPPoE) Runner

. /lib/functions.sh
. /lib/functions/network.sh

mkdir -p /tmp/campusauth
LOG="/tmp/campusauth/dogcom.log"
TMP_CONF="/tmp/campusauth/dogcom.conf"

log_msg() {
	printf '%s [drcom] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
}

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
		{
			[ -n "$username" ] && printf "username='%s'\n" "$username"
			[ -n "$password" ] && printf "password='%s'\n" "$password"
			if [ -f "$conf_file" ]; then
				grep -vE "^[[:space:]]*(username|password)[[:space:]]*=" "$conf_file" || true
			fi
		} > "$TMP_CONF"
		log_msg "Starting dogcom in DHCP mode (iface=${iface}, ip=${wanip})"
		dogcom -m dhcp -c "$TMP_CONF" -e -l "$LOG" >> "$LOG" 2>&1 || true
	else
		cp -f "$conf_file" "$TMP_CONF" 2>/dev/null || touch "$TMP_CONF"
		log_msg "Starting dogcom in PPPoE mode"
		dogcom -m pppoe -c "$TMP_CONF" -e -l "$LOG" >> "$LOG" 2>&1 || true
	fi
	log_msg "dogcom exited; retrying in 10s..."
	sleep 10
done
