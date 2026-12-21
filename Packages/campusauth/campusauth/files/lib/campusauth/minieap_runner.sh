#!/bin/sh
# SPDX-License-Identifier: MIT
# MiniEAP Extensible 802.1X Runner (Ruijie V3/V4 + Standard/H3C)

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ca_init_runtime
LOG="/tmp/campusauth/minieap.log"
CONF="/tmp/campusauth/minieap.conf"

log_msg() {
	printf '%s [minieap] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

ME_PID=""
cleanup() {
	[ -n "${ME_PID:-}" ] && kill "$ME_PID" 2>/dev/null || true
	[ -n "${CA_TRIM_PID:-}" ] && kill "$CA_TRIM_PID" 2>/dev/null || true
	rm -f /tmp/campusauth/8021x_ok "$CONF"
}
ca_start_log_trimmer "$LOG"
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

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

username="$(ca_sanitize_line "$username")"
password="$(ca_sanitize_line "$password")"
case "$iface" in
	''|*[!A-Za-z0-9_.-]*) iface="wan" ;;
esac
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

	# Pass credentials via 0600 conf-file so plaintext password never appears in ps / /proc/<pid>/cmdline.
	(
		umask 077
		cat > "$CONF" <<EOF
username=${username}
password=${password}
nic=${nic}
module=${module}
max-fail=${max_fail}
max-retries=${max_retries}
heartbeat=${heartbeat}
stage-timeout=${stage_timeout}
dhcp-type=${dhcp_type}
dhcp-script=/usr/bin/renewip ${iface}
EOF
	)

	log_msg "Starting minieap on ${nic} (module=${module}, dhcp_type=${dhcp_type})"
	# shellcheck disable=SC2086
	minieap --conf-file "$CONF" $extra_args >> "$LOG" 2>&1 &
	ME_PID=$!
	(
		waited_ok=0
		while [ "$waited_ok" -lt 20 ]; do
			kill -0 "$ME_PID" 2>/dev/null || exit 0
			if tail -n 30 "$LOG" 2>/dev/null | grep -qiE '认证成功|EAP_SUCCESS|SUCCESS|keepalive|online'; then
				touch /tmp/campusauth/8021x_ok
				exit 0
			fi
			sleep 1
			waited_ok=$((waited_ok + 1))
		done
		kill -0 "$ME_PID" 2>/dev/null && touch /tmp/campusauth/8021x_ok
	) &
	wait "$ME_PID" || true
	ME_PID=""
	rm -f /tmp/campusauth/8021x_ok
	log_msg "minieap exited; retrying in 10s..."
	sleep 10
done
