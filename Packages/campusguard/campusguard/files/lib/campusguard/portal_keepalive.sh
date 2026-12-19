#!/bin/sh
# SPDX-License-Identifier: MIT
# Pluggable Web Portal Keepalive & Auto-Relogin Daemon

. /lib/functions.sh

config_load campusguard
config_get cg_mode main mode "single_pc"
config_get pc_ua main pc_ua "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
config_get mb_ua main mb_ua "Mozilla/5.0 (Linux; Android 15; 24129PN74C) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36"
config_get check_url portal check_url ""
config_get interval portal check_interval "60"
config_get login_url portal login_url ""
config_get login_method portal login_method "GET"
config_get login_data portal login_data ""
config_get custom_script portal custom_script ""

if [ "$cg_mode" = "single_mb" ]; then
	probe_ua="$mb_ua"
	login_ua="$mb_ua"
	[ -n "$check_url" ] || check_url="http://connect.rom.miui.com/generate_204"
else
	login_ua="$pc_ua"
	if [ -z "$check_url" ] || [ "$check_url" = "http://connect.rom.miui.com/generate_204" ]; then
		check_url="http://www.msftconnecttest.com/connecttest.txt"
		probe_ua="Microsoft NCSI"
	else
		probe_ua="$pc_ua"
	fi
fi

[ "$interval" -ge 10 ] 2>/dev/null || interval=60

logger -t campusguard-portal "Portal keepalive started (interval=${interval}s, check=${check_url})"

while true; do
	code="$(curl -s -A "$probe_ua" -o /dev/null -w '%{http_code}' --max-time 5 "$check_url" 2>/dev/null || echo 000)"
	if [ "$code" != "204" ] && [ "$code" != "200" ]; then
		logger -t campusguard-portal "Connectivity check returned HTTP ${code}; attempting portal login"
		if [ -n "$custom_script" ] && [ -x "$custom_script" ]; then
			"$custom_script" >/tmp/campusguard-portal.log 2>&1 || true
		elif [ -n "$login_url" ]; then
			if [ "$login_method" = "POST" ]; then
				curl -s -A "$login_ua" -m 10 -X POST -d "$login_data" "$login_url" >/tmp/campusguard-portal.log 2>&1 || true
			else
				curl -s -A "$login_ua" -m 10 "$login_url" >/tmp/campusguard-portal.log 2>&1 || true
			fi
		fi
	fi
	sleep "$interval"
done
