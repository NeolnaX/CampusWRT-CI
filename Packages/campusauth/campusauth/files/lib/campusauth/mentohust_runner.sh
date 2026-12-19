#!/bin/sh
# SPDX-License-Identifier: MIT
# MentoHUST 802.1X Runner (Primary + Secondary Cascade + Auto-Reauth)

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ROLE="${1:-primary}"
ca_init_runtime
LOG="/tmp/campusauth/mentohust-${ROLE}.log"
CONF="/tmp/campusauth/mentohust-${ROLE}.conf"

log_msg() {
	printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$ROLE" "$1" >> "$LOG"
	ca_trim_log "$LOG"
}

ca_start_log_trimmer "$LOG"
trap '[ -n "${CA_TRIM_PID:-}" ] && kill "$CA_TRIM_PID" 2>/dev/null || true' EXIT

config_load campusauth
if [ "$ROLE" = "secondary" ]; then
	config_get username mentohust username2 ""
	config_get password mentohust password2 ""
	config_get iface mentohust iface2 "wan_mb"
	config_get start_mode mentohust start_mode2 "0"
	config_get dhcp_mode mentohust dhcp_mode2 "0"
else
	config_get username mentohust username ""
	config_get password mentohust password ""
	config_get iface mentohust iface "wan"
	config_get start_mode mentohust start_mode "0"
	config_get dhcp_mode mentohust dhcp_mode "0"
fi

config_get ip mentohust ip "0.0.0.0"
config_get mask mentohust mask "0.0.0.0"
config_get gateway mentohust gateway "0.0.0.0"
config_get dns mentohust dns "0.0.0.0"
config_get ping_host mentohust ping_host "0.0.0.0"
config_get timeout mentohust timeout "8"
config_get echo_interval mentohust echo_interval "30"
config_get restart_wait mentohust restart_wait "15"
config_get max_fail mentohust max_fail "0"
config_get version mentohust version "0.00"
config_get data_dir mentohust data_dir "/etc/mentohust/"

[ -n "$username" ] || { log_msg "ERROR: username is empty"; exit 1; }

if [ "$ROLE" = "secondary" ]; then
	log_msg "Waiting for primary 802.1X authentication..."
	waited=0
	while [ ! -f /tmp/campusauth/8021x_ok ] && [ "$waited" -lt 60 ]; do
		sleep 1
		waited=$((waited + 1))
	done
fi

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

	(
		umask 077
		cat > "$CONF" <<EOF
[MentoHUST]
Username=${username}
Password=${password}
Nic=${nic}
IP=${ip}
Mask=${mask}
Gateway=${gateway}
DNS=${dns}
PingHost=${ping_host}
Timeout=${timeout}
EchoInterval=${echo_interval}
RestartWait=${restart_wait}
MaxFail=${max_fail}
StartMode=${start_mode}
DhcpMode=${dhcp_mode}
DaemonMode=0
ShowNotify=0
Version=${version}
DataFile=${data_dir}
dhcpscript=/usr/bin/renewip ${iface}
EOF
	)

	log_msg "Starting mentohust on ${nic} (iface=${iface}, dhcp_mode=${dhcp_mode}, start_mode=${start_mode})"
	if [ "$ROLE" = "primary" ]; then
		( sleep 5; pidof mentohust >/dev/null 2>&1 && touch /tmp/campusauth/8021x_ok ) &
	fi
	mentohust -C"$CONF" >> "$LOG" 2>&1 || true
	rm -f /tmp/campusauth/8021x_ok
	log_msg "mentohust exited; retrying in 10s..."
	sleep 10
done
