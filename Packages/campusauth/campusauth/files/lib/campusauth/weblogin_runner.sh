#!/bin/sh
# SPDX-License-Identifier: MIT
# Open-Source Pluggable Campus WebLogin Engine (Single & Dual-WAN Interface-Bound)
# Supports 7 presets + custom shell scripts + {{USER}}/{{PASS}}/{{WAN_IP}}/{{WAN_MAC}}/{{REDIRECT_URL}}/{{QUERY}}
# Usage: weblogin_runner.sh [primary|secondary] [--once]

. /lib/functions.sh
. /lib/functions/network.sh
. /lib/campusauth/common.sh

ROLE="primary"
ONCE=0
MD_ENV=""
while [ $# -gt 0 ]; do
	case "$1" in
		secondary) ROLE="secondary" ;;
		primary)   ROLE="primary" ;;
		--once)    ONCE=1 ;;
		--md-env)
			shift
			MD_ENV="${1:-}"
			ROLE="multidial"
			;;
	esac
	shift
done

ca_init_runtime
if [ "$ROLE" = "multidial" ] && [ -n "$MD_ENV" ] && [ -r "$MD_ENV" ]; then
	LOG="/tmp/campusauth/weblogin.log"
	TAG="md_wl"
elif [ "$ROLE" = "secondary" ]; then
	LOG="/tmp/campusauth/weblogin-secondary.log"
	TAG="weblogin2"
else
	LOG="/tmp/campusauth/weblogin.log"
	TAG="weblogin"
fi

log_msg() {
	printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$TAG" "$1" >> "$LOG"
	if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
		tail -n 200 "$LOG" > "${LOG}.tmp" && mv -f "${LOG}.tmp" "$LOG"
	fi
}

config_load campusauth
config_get preset weblogin preset "generic_get"
config_get iface weblogin iface "wan"
config_get username weblogin username ""
config_get password weblogin password ""
config_get login_url weblogin login_url ""
config_get srun_ac_id weblogin srun_ac_id "1"
config_get post_data weblogin post_data ""
config_get ua weblogin user_agent "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
config_get extra_headers weblogin extra_headers ""
config_get check_url weblogin check_url "http://connect.rom.miui.com/generate_204"
config_get interval weblogin check_interval "60"
config_get custom_script weblogin custom_script "/etc/campusauth/weblogin-custom.sh"

if [ "$ROLE" = "multidial" ] && [ -n "$MD_ENV" ] && [ -r "$MD_ENV" ]; then
	# shellcheck source=/dev/null
	. "$MD_ENV"
	TAG="md_${iface:-wl}"
	LOG="/tmp/campusauth/weblogin.log"
	[ -n "${MD_PID_FILE:-}" ] && echo "$$" > "$MD_PID_FILE"
elif [ "$ROLE" = "secondary" ]; then
	config_get iface2 weblogin iface2 "wan_mb"
	config_get preset2 weblogin preset2 ""
	config_get username2 weblogin username2 ""
	config_get password2 weblogin password2 ""
	config_get login_url2 weblogin login_url2 ""
	config_get post_data2 weblogin post_data2 ""
	config_get ua2 weblogin user_agent2 "Mozilla/5.0 (Linux; Android 15; 24129PN74C) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36"
	config_get check_url2 weblogin check_url2 ""
	config_get custom_script2 weblogin custom_script2 ""

	iface="${iface2:-wan_mb}"
	[ -n "$preset2" ] && preset="$preset2"
	[ -n "$username2" ] && username="$username2"
	[ -n "$password2" ] && password="$password2"
	[ -n "$login_url2" ] && login_url="$login_url2"
	[ -n "$post_data2" ] && post_data="$post_data2"
	ua="$ua2"
	[ -n "$check_url2" ] && check_url="$check_url2"
	[ -n "$custom_script2" ] && custom_script="$custom_script2"
fi

[ "$interval" -ge 10 ] 2>/dev/null || interval=60

url_encode() {
	LC_ALL=C awk '
	BEGIN {
		for (i = 1; i <= 255; i++) ord[sprintf("%c", i)] = i
	}
	{
		if (NR > 1) printf "%%0A"
		n = length($0)
		for (i = 1; i <= n; i++) {
			c = substr($0, i, 1)
			if (c ~ /^[A-Za-z0-9._~-]$/) printf "%s", c
			else printf "%%%02X", ord[c]
		}
	}' <<EOF
$1
EOF
}

# Placeholder substitution with automatic RFC 3986 URL-encoding for {{USER}}/{{PASS}}
# (plus {{QUERY_ENC}} for Ruijie ePortal and {{RAW_USER}}/{{RAW_PASS}} for custom JSON bodies)
render_tpl() {
	local u_enc p_enc q_enc r_enc
	u_enc="$(url_encode "$username")"
	p_enc="$(url_encode "$password")"
	q_enc="$(url_encode "$QUERY")"
	r_enc="$(url_encode "$REDIRECT_URL")"
	awk \
		-v u="$u_enc" \
		-v p="$p_enc" \
		-v ru="$username" \
		-v rp="$password" \
		-v ip="$WAN_IP" \
		-v mac="$WAN_MAC" \
		-v rurl="$REDIRECT_URL" \
		-v rurl_enc="$r_enc" \
		-v qry="$QUERY" \
		-v qry_enc="$q_enc" '
	function repl(str, key, val,   out, idx, klen) {
		klen = length(key)
		out = ""
		while ((idx = index(str, key)) > 0) {
			out = out substr(str, 1, idx - 1) val
			str = substr(str, idx + klen)
		}
		return out str
	}
	{
		s = $0
		s = repl(s, "{{USER_ENC}}", u)
		s = repl(s, "{{PASS_ENC}}", p)
		s = repl(s, "{{RAW_USER}}", ru)
		s = repl(s, "{{RAW_PASS}}", rp)
		s = repl(s, "{{USER}}", u)
		s = repl(s, "{{PASS}}", p)
		s = repl(s, "{{WAN_IP}}", ip)
		s = repl(s, "{{WAN_MAC}}", mac)
		s = repl(s, "{{REDIRECT_URL_ENC}}", rurl_enc)
		s = repl(s, "{{REDIRECT_URL}}", rurl)
		s = repl(s, "{{QUERY_ENC}}", qry_enc)
		s = repl(s, "{{QUERY}}", qry)
		printf "%s", s
	}' <<EOF
$1
EOF
}

do_srun4k_login() {
	local base_url="$1"
	local resp_file="$2"
	local origin ac_id="$srun_ac_id"

	[ -n "$base_url" ] || base_url="$REDIRECT_URL"
	origin="$(printf '%s' "$base_url" | sed -n 's#^\(https\{0,1\}://[^/?]*\).*#\1#p')"
	if [ -z "$origin" ]; then
		log_msg "ERROR: Srun 4K requires portal URL (e.g. http://10.0.0.55) in login_url or 302 redirect"
		return 1
	fi

	# Auto-extract ac_id from portal redirect query or base_url query using POSIX BRE
	local redir_ac url_q=""
	case "$base_url" in
		*\?*) url_q="${base_url#*\?}" ;;
	esac
	redir_ac="$(printf '%s&%s\n' "$QUERY" "$url_q" | tr '&?' '\n\n' | sed -n 's/^ac_id=\([0-9][0-9]*\)$/\1/p' | head -n 1)"
	[ -n "$redir_ac" ] && ac_id="$redir_ac"
	[ -n "$ac_id" ] || ac_id="1"

	if ! command -v campus-srun-sign >/dev/null 2>&1; then
		log_msg "ERROR: campus-srun-sign binary missing"
		return 1
	fi

	local ts u_enc chal_file="/tmp/campusauth/${TAG}_srun_chal.txt"
	ts="$(date +%s)"
	u_enc="$(url_encode "$username")"

	local chal_url="${origin}/cgi-bin/get_challenge?callback=jQuery1124001&username=${u_enc}&ip=${WAN_IP}&_=${ts}000"
	curl -s --interface "$WAN_DEV" -m 8 -A "$ua" -o "$chal_file" "$chal_url" 2>/dev/null || return 1

	local token srv_ip
	token="$(sed -n 's/.*"challenge"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$chal_file" | head -n 1)"
	srv_ip="$(sed -n 's/.*"client_ip"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$chal_file" | head -n 1)"
	[ -n "$srv_ip" ] || srv_ip="$WAN_IP"
	if [ -z "$token" ]; then
		log_msg "ERROR: Srun 4K get_challenge did not return token: $(head -c 140 "$chal_file" | tr '\r\n' ' ')"
		return 1
	fi

	local signed hmd5 info chksum info_enc os_name="Windows+10" dev_name="Windows"
	case "$ua" in
		*Android*|*Mobile*) os_name="Android"; dev_name="Linux" ;;
	esac
	signed="$(SRUN_PASS="$password" campus-srun-sign "$token" "$username" "-" "$srv_ip" "$ac_id" 2>/dev/null)" || return 1
	hmd5="$(printf '%s' "$signed" | awk -F '\t' '{print $1}')"
	info="$(printf '%s' "$signed" | awk -F '\t' '{print $2}')"
	chksum="$(printf '%s' "$signed" | awk -F '\t' '{print $3}')"
	info_enc="$(url_encode "$info")"

	local portal_url="${origin}/cgi-bin/srun_portal?callback=jQuery1124001&action=login&username=${u_enc}&password=%7BMD5%7D${hmd5}&os=${os_name}&name=${dev_name}&double_stack=0&chksum=${chksum}&info=${info_enc}&ac_id=${ac_id}&ip=${srv_ip}&n=200&type=1&_=${ts}001"
	curl -s --interface "$WAN_DEV" -m 10 -A "$ua" -o "$resp_file" "$portal_url" 2>/dev/null || return 1
	log_msg "Srun 4K ({SRBX1}) response (ac_id=${ac_id}, ip=${srv_ip}): $(head -c 180 "$resp_file" | tr '\r\n' ' ')"
	grep -qiE '"error"[[:space:]]*:[[:space:]]*"ok"|"res"[[:space:]]*:[[:space:]]*"ok"|login_ok|suc_msg' "$resp_file"
}

do_login() {
	network_flush_cache
	WAN_IP=""
	WAN_DEV=""
	WAN_MAC=""
	REDIRECT_URL=""
	QUERY=""

	network_get_ipaddr WAN_IP "$iface"
	network_get_device WAN_DEV "$iface"
	[ -n "$WAN_DEV" ] || WAN_DEV="$(uci -q get "network.${iface}.device")"
	[ -n "$WAN_DEV" ] && [ -r "/sys/class/net/${WAN_DEV}/address" ] && WAN_MAC="$(cat "/sys/class/net/${WAN_DEV}/address")"

	if [ -z "$WAN_DEV" ] || [ -z "$WAN_IP" ]; then
		log_msg "Interface ${iface} has no active IPv4 yet (dev=${WAN_DEV:-none}); skipping cycle"
		return 1
	fi

	local hdr="/tmp/campusauth/${TAG}_hdr.txt"
	local pbody="/tmp/campusauth/${TAG}_probe.txt"
	local resp="/tmp/campusauth/${TAG}_resp.txt"

	# Bind probe strictly to this WAN interface so dual-WAN (Wired + Campus Wi-Fi) checks each link independently
	local code
	code="$(curl -s --interface "$WAN_DEV" -D "$hdr" -o "$pbody" -w '%{http_code}' -A "$ua" --max-time 5 "$check_url" 2>/dev/null || echo 000)"
	if [ "$code" = "204" ] && [ "$ONCE" != "1" ]; then
		return 0
	fi

	# Capture Captive Portal 302 Location or JS href redirect for {{REDIRECT_URL}} / {{QUERY}}
	if [ "$code" = "301" ] || [ "$code" = "302" ] || [ "$code" = "303" ] || [ "$code" = "307" ]; then
		REDIRECT_URL="$(grep -i '^Location:' "$hdr" | head -n 1 | sed 's/^[Ll]ocation:[[:space:]]*//; s/\r$//')"
	fi
	if [ -z "$REDIRECT_URL" ] && [ -s "$pbody" ]; then
		REDIRECT_URL="$(sed -n "s/.*location\.href[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" "$pbody" | head -n 1)"
	fi
	case "$REDIRECT_URL" in
		*\?*) QUERY="${REDIRECT_URL#*\?}" ;;
		*)    QUERY="" ;;
	esac

	log_msg "Triggering login (preset=${preset}, iface=${iface}, dev=${WAN_DEV}, ip=${WAN_IP}, probe=${code}, query_len=${#QUERY})"

	local lcode=""
	case "$preset" in
		custom_script)
			if [ -x "$custom_script" ]; then
				CG_USER="$username" CG_PASS="$password" CG_WAN_IP="$WAN_IP" \
				CG_WAN_MAC="$WAN_MAC" CG_WAN_DEV="$WAN_DEV" CG_IFACE="$iface" \
				CG_REDIRECT_URL="$REDIRECT_URL" CG_QUERY="$QUERY" CG_UA="$ua" \
				"$custom_script" >> "$LOG" 2>&1
				return $?
			else
				log_msg "ERROR: custom script not executable: ${custom_script}"
				return 1
			fi
			;;
		drcom_web)
			local tpl target
			tpl="$login_url"
			[ -n "$tpl" ] || tpl='http://10.0.0.1/drcom/login?callback=dr1003&DDDDD={{USER}}&upass={{PASS}}&0MKKey=123456&R1=0&R3=0&R6=0&para=00&v6ip='
			target="$(render_tpl "$tpl")"
			lcode="$(curl -s --interface "$WAN_DEV" -m 10 -A "$ua" -o "$resp" -w '%{http_code}' "$target" 2>/dev/null || echo 000)"
			log_msg "Dr.COM Web response (HTTP ${lcode}): $(head -c 160 "$resp" | tr '\r\n' ' ')"
			case "$lcode" in 2??|3??) ;; *) return 1 ;; esac
			if grep -qiE '"result"[[:space:]]*:[[:space:]]*0|"ret_code"[[:space:]]*:[[:space:]]*[^0]|password error|认证失败|密码错误' "$resp" 2>/dev/null; then
				return 1
			fi
			;;
		ruijie_eportal)
			local target dtpl data
			target="$(render_tpl "$login_url")"
			dtpl="$post_data"
			[ -n "$dtpl" ] || dtpl='userId={{USER}}&password={{PASS}}&service=&queryString={{QUERY_ENC}}&operatorPwd=&operatorUserId=&validcode=&passwordEncrypt=false'
			data="$(render_tpl "$dtpl")"
			lcode="$(curl -s --interface "$WAN_DEV" -m 10 -A "$ua" -X POST -d "$data" -o "$resp" -w '%{http_code}' "$target" 2>/dev/null || echo 000)"
			log_msg "Ruijie ePortal response (HTTP ${lcode}): $(head -c 160 "$resp" | tr '\r\n' ' ')"
			case "$lcode" in 2??|3??) ;; *) return 1 ;; esac
			if grep -qiE '"result"[[:space:]]*:[[:space:]]*"fail"|password error|认证失败|密码错误' "$resp" 2>/dev/null; then
				return 1
			fi
			;;
		srun4k)
			do_srun4k_login "$login_url" "$resp"
			return $?
			;;
		srun)
			local target dtpl data
			target="$(render_tpl "$login_url")"
			dtpl="$post_data"
			[ -n "$dtpl" ] || dtpl='action=login&username={{USER}}&password={{PASS}}&ac_id=1&ip={{WAN_IP}}'
			data="$(render_tpl "$dtpl")"
			lcode="$(curl -s --interface "$WAN_DEV" -m 10 -A "$ua" -X POST -d "$data" -o "$resp" -w '%{http_code}' "$target" 2>/dev/null || echo 000)"
			log_msg "Srun Portal response (HTTP ${lcode}): $(head -c 160 "$resp" | tr '\r\n' ' ')"
			case "$lcode" in 2??|3??) ;; *) return 1 ;; esac
			if grep -qiE '"error"[[:space:]]*:[[:space:]]*"[^o]|password error|认证失败|密码错误' "$resp" 2>/dev/null; then
				return 1
			fi
			;;
		wispr)
			/lib/campusauth/esurfing_runner.sh --once --iface "$iface"
			return $?
			;;
		generic_post)
			local target data
			target="$(render_tpl "$login_url")"
			data="$(render_tpl "$post_data")"
			[ -n "$target" ] || { log_msg "ERROR: login_url is empty"; return 1; }
			lcode="$(curl -s --interface "$WAN_DEV" -m 10 -A "$ua" ${extra_headers:+-H "$extra_headers"} -X POST -d "$data" -o "$resp" -w '%{http_code}' "$target" 2>/dev/null || echo 000)"
			log_msg "POST login response (HTTP ${lcode}): $(head -c 160 "$resp" | tr '\r\n' ' ')"
			case "$lcode" in 2??|3??) ;; *) return 1 ;; esac
			;;
		generic_get|*)
			local target
			target="$(render_tpl "$login_url")"
			[ -n "$target" ] || { log_msg "ERROR: login_url is empty"; return 1; }
			lcode="$(curl -s --interface "$WAN_DEV" -m 10 -A "$ua" ${extra_headers:+-H "$extra_headers"} -o "$resp" -w '%{http_code}' "$target" 2>/dev/null || echo 000)"
			log_msg "GET login response (HTTP ${lcode}): $(head -c 160 "$resp" | tr '\r\n' ' ')"
			case "$lcode" in 2??|3??) ;; *) return 1 ;; esac
			;;
	esac
	return 0
}

if [ "$ONCE" = "1" ]; then
	do_login
	exit $?
fi

while true; do
	if ! do_login; then
		[ -x /lib/campusauth/notify.sh ] && /lib/campusauth/notify.sh auth_fail "网页认证失败 (${iface})" "WebLogin (${preset}) 在接口 ${iface} 登录失败，请检查账号密码、校园网余额或日志。" >/dev/null 2>&1 &
	fi
	sleep "$interval"
done
