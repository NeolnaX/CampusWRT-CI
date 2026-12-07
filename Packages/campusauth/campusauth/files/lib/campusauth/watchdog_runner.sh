#!/bin/sh
# SPDX-License-Identifier: MIT
# Unified Outer-Network Watchdog for CampusAuth (mentohust / minieap / drcom / atclient / esurfing / weblogin)

. /lib/functions.sh

ONCE=0
[ "${1:-}" = "--once" ] && ONCE=1

mkdir -p /tmp/campusauth
LOG="/tmp/campusauth/watchdog.log"

log_msg() {
	printf '%s [watchdog] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
		tail -n 200 "$LOG" > "${LOG}.tmp" && mv -f "${LOG}.tmp" "$LOG"
	fi
}

config_load campusauth
config_get targets watchdog targets "223.5.5.5 119.29.29.29"
config_get check_url watchdog check_url ""
config_get interval watchdog interval "30"
config_get max_fail watchdog max_fail "3"
config_get action watchdog action "ifup_reauth"

case "$interval" in ''|*[!0-9]*) interval=30 ;; esac
[ "$interval" -lt 10 ] && interval=10
case "$max_fail" in ''|*[!0-9]*) max_fail=3 ;; esac
[ "$max_fail" -lt 1 ] && max_fail=1

probe_online() {
	if [ -n "$check_url" ]; then
		local code
		code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 "$check_url" 2>/dev/null || echo 000)"
		[ "$code" = "204" ] || [ "$code" = "200" ] && return 0
	fi
	for host in $targets; do
		if ping -c 1 -W 3 "$host" >/dev/null 2>&1; then
			return 0
		fi
	done
	return 1
}

trigger_recovery() {
	log_msg "Connectivity lost (${fail_cnt}/${max_fail} failures) -> executing action=${action}"
	case "$action" in
		reauth)
			/etc/init.d/campusauth restart >/dev/null 2>&1 &
			;;
		ifup_reauth)
			/usr/bin/campus-auto-ifup >/dev/null 2>&1 &
			;;
		reboot)
			log_msg "Watchdog triggering scheduled reboot"
			sleep 3
			reboot
			;;
	esac
}

if [ "$ONCE" = "1" ]; then
	if probe_online; then
		log_msg "Probe OK"
		exit 0
	else
		log_msg "Probe FAILED"
		exit 1
	fi
fi

log_msg "Watchdog started (targets='${targets}' check_url='${check_url}' interval=${interval}s max_fail=${max_fail} action=${action})"
fail_cnt=0
while true; do
	if probe_online; then
		[ "$fail_cnt" -gt 0 ] && log_msg "Connectivity restored after ${fail_cnt} failed probes"
		fail_cnt=0
	else
		fail_cnt=$((fail_cnt + 1))
		log_msg "Probe failed (${fail_cnt}/${max_fail})"
		if [ "$fail_cnt" -ge "$max_fail" ]; then
			trigger_recovery
			fail_cnt=0
			sleep 20
		fi
	fi
	sleep "$interval"
done
