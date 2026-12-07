#!/bin/sh
# SPDX-License-Identifier: MIT
# Pluggable Web Portal Keepalive & Auto-Relogin Daemon

. /lib/functions.sh

config_load campusguard
config_get check_url portal check_url "http://connect.rom.miui.com/generate_204"
config_get interval portal check_interval "60"
config_get login_url portal login_url ""
config_get login_method portal login_method "GET"
config_get login_data portal login_data ""
config_get custom_script portal custom_script ""

[ "$interval" -ge 10 ] 2>/dev/null || interval=60

logger -t campusguard-portal "Portal keepalive started (interval=${interval}s, check=${check_url})"

while true; do
	code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$check_url" 2>/dev/null || echo 000)"
	if [ "$code" != "204" ] && [ "$code" != "200" ]; then
		logger -t campusguard-portal "Connectivity check returned HTTP ${code}; attempting portal login"
		if [ -n "$custom_script" ] && [ -x "$custom_script" ]; then
			"$custom_script" >/tmp/campusguard-portal.log 2>&1 || true
		elif [ -n "$login_url" ]; then
			if [ "$login_method" = "POST" ]; then
				curl -s -m 10 -X POST -d "$login_data" "$login_url" >/tmp/campusguard-portal.log 2>&1 || true
			else
				curl -s -m 10 "$login_url" >/tmp/campusguard-portal.log 2>&1 || true
			fi
		fi
	fi
	sleep "$interval"
done
