#!/bin/sh
# SPDX-License-Identifier: MIT
# Clean-Room China Telecom ESurfing (Yunnan adial_yn & Hubei FeiYoung) WISPr Portal & PPPoE Runner
# Zero heavy dependencies (POSIX sh + curl); runs identically on x86_64 & ARM routers.

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ONCE=0
OVERRIDE_IFACE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--once) ONCE=1 ;;
		--iface) shift; OVERRIDE_IFACE="${1:-}" ;;
	esac
	shift
done

ca_init_runtime
LOG="/tmp/campusauth/esurfing.log"
GUID_FILE="/etc/campusauth/esurfing.guid"

log_msg() {
	printf '%s [esurfing] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
	# Cap log size to protect tmpfs on low-RAM ARM routers
	if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
		tail -n 200 "$LOG" > "${LOG}.tmp" && mv -f "${LOG}.tmp" "$LOG"
	fi
}

ensure_guid() {
	if [ ! -f "$GUID_FILE" ]; then
		mkdir -p "$(dirname "$GUID_FILE")"
		if [ -r /proc/sys/kernel/random/uuid ]; then
			cat /proc/sys/kernel/random/uuid > "$GUID_FILE"
		else
			printf 'cg-%s\n' "$(date +%s)" > "$GUID_FILE"
		fi
	fi
	cat "$GUID_FILE"
}

extract_xml_tag() {
	local tag="$1"
	local file="$2"
	sed -n "s:.*<${tag}>\([^<]*\)</${tag}>.*:\1:p" "$file" | head -n 1
}

config_load campusauth
config_get profile esurfing profile "hubei_mac"
config_get iface esurfing iface "wan"
[ -n "$OVERRIDE_IFACE" ] && iface="$OVERRIDE_IFACE"
config_get username esurfing username ""
config_get password esurfing password ""
config_get probe_url esurfing probe_url "http://www.baidu.com/"
config_get interval esurfing check_interval "60"
config_get_bool auto_reconnect esurfing auto_reconnect 1

[ "$interval" -ge 10 ] 2>/dev/null || interval=60
[ -n "$username" ] || { log_msg "ERROR: username is empty"; exit 1; }

do_wispr_login() {
	local guid ua post_user
	guid="$(ensure_guid)"
	case "$profile" in
		yunnan_web)
			ua="ChinaNetClient/1.1.3815 (B6EA; Windows 10)"
			post_user="!^B6EA${username}"
			;;
		hubei_android)
			ua="ChinaNetClient/Android (Adcm0)"
			post_user="!^Adcm0${username}"
			;;
		generic_wispr)
			ua="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
			post_user="${username}"
			;;
		hubei_mac|*)
			ua="ChinaNetClient/1.0.2667 (Mswx; OSX10.16.0)"
			post_user="!^Mswx0${username}"
			;;
	esac

	local hdr="/tmp/campusauth/esurfing_hdr.txt"
	local body="/tmp/campusauth/esurfing_body.txt"
	local wan_dev="" iface_opt=""
	network_flush_cache
	network_get_device wan_dev "$iface"
	local code
	if [ -n "$wan_dev" ]; then
		code="$(curl -s --interface "$wan_dev" -D "$hdr" -o "$body" -w '%{http_code}' -A "$ua" --max-time 8 "$probe_url" 2>/dev/null || echo 000)"
	else
		code="$(curl -s -D "$hdr" -o "$body" -w '%{http_code}' -A "$ua" --max-time 8 "$probe_url" 2>/dev/null || echo 000)"
	fi

	if [ "$code" = "204" ]; then
		log_msg "Online (HTTP 204)"
		return 0
	fi

	local loc=""
	if [ "$code" = "302" ] || [ "$code" = "301" ] || [ "$code" = "307" ]; then
		loc="$(grep -i '^Location:' "$hdr" | head -n 1 | sed 's/^[Ll]ocation:[[:space:]]*//; s/\r$//')"
	fi

	# Fetch portal XML if redirected
	if [ -n "$loc" ]; then
		log_msg "Portal redirect detected (${code}) -> ${loc}"
		if [ -n "$wan_dev" ]; then
			curl -s --interface "$wan_dev" -L -o "$body" -A "$ua" --max-time 8 "$loc" 2>/dev/null || true
		else
			curl -s -L -o "$body" -A "$ua" --max-time 8 "$loc" 2>/dev/null || true
		fi
	fi

	local login_url
	login_url="$(extract_xml_tag "LoginURL" "$body")"
	if [ -z "$login_url" ]; then
		if [ "$code" = "200" ] && ! grep -qi "WISPAccessGatewayParam\|LoginURL" "$body"; then
			log_msg "Probe returned HTTP 200 without portal redirect (already online)"
			return 0
		fi
		log_msg "No WISPr LoginURL found in response (HTTP ${code})"
		return 1
	fi

	log_msg "Posting WISPr login (${profile}, dev=${wan_dev:-auto}, guid=${guid}) to ${login_url}"
	local resp="/tmp/campusauth/esurfing_resp.txt"
	if [ -n "$wan_dev" ]; then
		curl -s --interface "$wan_dev" -o "$resp" -A "$ua" --max-time 10 \
			--data-urlencode "UserName=${post_user}" \
			--data-urlencode "Password=${password}" \
			--data-urlencode "button=Login" \
			--data-urlencode "FNAME=0" \
			--data-urlencode "OriginatingServer=${probe_url}" \
			--data-urlencode "nkcguid=${guid}" \
			"$login_url" 2>/dev/null || true
	else
		curl -s -o "$resp" -A "$ua" --max-time 10 \
			--data-urlencode "UserName=${post_user}" \
			--data-urlencode "Password=${password}" \
			--data-urlencode "button=Login" \
			--data-urlencode "FNAME=0" \
			--data-urlencode "OriginatingServer=${probe_url}" \
			--data-urlencode "nkcguid=${guid}" \
			"$login_url" 2>/dev/null || true
	fi

	local rcode rmsg logoff_url
	rcode="$(extract_xml_tag "ResponseCode" "$resp")"
	rmsg="$(extract_xml_tag "ReplyMessage" "$resp")"
	logoff_url="$(extract_xml_tag "LogoffURL" "$resp")"
	[ -n "$logoff_url" ] && printf '%s\n' "$logoff_url" > /tmp/campusauth/esurfing_logoff_url
	log_msg "WISPr login result: ResponseCode=${rcode:-unknown} ReplyMessage=${rmsg:-none}"

	[ "$rcode" = "50" ] || [ "$rcode" = "0" ] || grep -qi "success\|ok" "$resp"
}

# Handle Yunnan PPPoE prefix mode (adial_yn_pppoe equivalent)
if [ "$profile" = "yunnan_pppoe" ]; then
	prefixed_user="!^B6EA${username}"
	if [ "$(uci -q get "network.${iface}.proto")" != "pppoe" ] || \
	   [ "$(uci -q get "network.${iface}.username")" != "$prefixed_user" ]; then
		ESURFING_PASS="$password" /usr/bin/campus-switch-pppoe "$iface" "$prefixed_user" "" "pppoe" 20 || true
		log_msg "Applied Yunnan ESurfing PPPoE prefix (!^B6EA) to ${iface}"
	fi
	[ "$ONCE" = "1" ] && exit 0
	while true; do sleep "$interval"; done
fi

# Handle Yunnan DHCP -> WISPr Auth -> PPPoE switch flow (switch_dhcp + switch_pppoe equivalent)
if [ "$profile" = "yunnan_dhcp_pppoe" ]; then
	log_msg "Starting Yunnan DHCP->Auth->PPPoE flow on ${iface}"
	/usr/bin/campus-switch-dhcp "$iface" 20 || true
	profile="yunnan_web"
	do_wispr_login || true
	prefixed_user="!^B6EA${username}"
	ESURFING_PASS="$password" /usr/bin/campus-switch-pppoe "$iface" "$prefixed_user" "" "pppoe" 25 || true
	[ "$ONCE" = "1" ] && exit 0
	while true; do sleep "$interval"; done
fi

if [ "$ONCE" = "1" ]; then
	do_wispr_login
	exit $?
fi

while true; do
	do_wispr_login || true
	[ "$auto_reconnect" = "1" ] || break
	sleep "$interval"
done
