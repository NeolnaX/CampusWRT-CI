#!/bin/sh
# SPDX-License-Identifier: MIT
# CampusAuth Captive-Portal Auto-Detector
# Probes WAN captive-portal redirect & HTML fingerprint to recommend exact protocol + login URL.

. /lib/functions.sh
. /lib/functions/network.sh

json_esc() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\r//g' -e 's/\t/ /g' | tr '\n' ' '
}

IFACE="${1:-wan}"
network_flush_cache
WAN_IP=""
WAN_DEV=""
network_get_ipaddr WAN_IP "$IFACE"
network_get_device WAN_DEV "$IFACE"
[ -n "$WAN_DEV" ] || WAN_DEV="$(uci -q get "network.${IFACE}.device" || true)"

if [ -z "$WAN_IP" ] || [ -z "$WAN_DEV" ]; then
	cat <<EOF
{"ok":true,"detected":"no_ip","label":"WAN 未获取到 IPv4 地址","recommend_tab":"mentohust","preset":"","login_url":"","srun_ac_id":"1","redirect_url":"","http_code":"000","hint":"请先检查网线连接；如果学校需先通过 802.1X 或 PPPoE 拨号才能拿到 IP，请尝试 MentoHUST / MiniEAP / NetKeeper。"}
EOF
	exit 0
fi

TMPDIR="/tmp/campusauth"
mkdir -p "$TMPDIR"
HDR="${TMPDIR}/detect_hdr.$$"
BODY="${TMPDIR}/detect_body.$$"
BODY2="${TMPDIR}/detect_body2.$$"
trap 'rm -f "$HDR" "$BODY" "$BODY2"' EXIT INT TERM

UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
CODE="$(curl -s --interface "$WAN_DEV" -D "$HDR" -o "$BODY" -w '%{http_code}' -A "$UA" --max-time 4 "http://connect.rom.miui.com/generate_204" 2>/dev/null || echo 000)"

if [ "$CODE" = "204" ]; then
	cat <<EOF
{"ok":true,"detected":"already_online","label":"外网已连通（无需认证）","recommend_tab":"","preset":"","login_url":"","srun_ac_id":"1","redirect_url":"","http_code":"204","hint":"当前 WAN (${WAN_DEV} / ${WAN_IP}) 探测返回 HTTP 204，已正常访问公网。如需检测认证页，可在断网/未认证状态下点击探测。"}
EOF
	exit 0
fi

if [ "$CODE" = "000" ]; then
	cat <<EOF
{"ok":true,"detected":"timeout","label":"外网探测超时（网关无 HTTP 劫持响应）","recommend_tab":"mentohust","preset":"","login_url":"","srun_ac_id":"1","redirect_url":"","http_code":"000","hint":"WAN 已获 IP (${WAN_IP})，但 HTTP 探测超时。部分高校需先运行 802.1X (MentoHUST/MiniEAP)、Dr.COM (DogCom)、ATClient 或广东天翼 ESurfingClient。"}
EOF
	exit 0
fi

REDIR=""
case "$CODE" in
	301|302|303|307|308)
		REDIR="$(grep -i '^Location:' "$HDR" | head -n 1 | sed 's/^[Ll]ocation:[[:space:]]*//; s/\r$//')"
		;;
esac
if [ -z "$REDIR" ] && [ -s "$BODY" ]; then
	REDIR="$(sed -n "s/.*location\.href[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" "$BODY" | head -n 1)"
fi
if [ -z "$REDIR" ] && [ -s "$BODY" ]; then
	REDIR="$(sed -n "s/.*[Uu][Rr][Ll]=\([^'\">[:space:]]*\).*/\1/p" "$BODY" | head -n 1)"
fi

if [ -n "$REDIR" ]; then
	curl -s --interface "$WAN_DEV" -L --max-redirs 2 -m 4 -A "$UA" "$REDIR" 2>/dev/null | head -c 32768 > "$BODY2" || true
fi

SAMPLE="$(printf '%s\n' "$REDIR"; head -c 16384 "$BODY" 2>/dev/null; head -c 16384 "$BODY2" 2>/dev/null)"
ORIGIN="$(printf '%s' "$REDIR" | sed -n 's#^\(https\{0,1\}://[^/?]*\).*#\1#p')"
AC_ID="$(printf '%s' "$REDIR" | tr '&?' '\n\n' | sed -n 's/^ac_id=\([0-9][0-9]*\)$/\1/p' | head -n 1)"
[ -n "$AC_ID" ] || AC_ID="1"

DETECTED="generic_portal"
LABEL="通用网页认证 (Captive Portal)"
REC_TAB="weblogin"
PRESET="generic_get"
LOGIN_URL="${REDIR:-$ORIGIN}"
HINT="检测到网页重定向（HTTP ${CODE}），已捕获认证页地址；可按实际抓包参数在 WebLogin 模板中微调。"

if printf '%s' "$SAMPLE" | grep -qiE '14\.146\.227\.141|121\.8\.177\.212|enet\.10000\.gd\.cn|esurfing|gd\.189'; then
	DETECTED="esurfing_gd"
	LABEL="广东电信天翼校园 (ESurfingClient)"
	REC_TAB="esurfingclient"
	PRESET=""
	LOGIN_URL="$ORIGIN"
	HINT="检测到广东电信天翼特征！建议直接前往「广东天翼 (ESurfing)」标签页单线登录，或前往「CampusMWAN 多线与多拨」一键单线多拨。"
elif printf '%s' "$SAMPLE" | grep -qiE 'srun_portal|cgi-bin/get_challenge|srun_bx1|srun3000|srun4000|ac_id='; then
	DETECTED="srun4k"
	LABEL="深澜校园网 (Srun 4000/4K 加密认证)"
	REC_TAB="weblogin"
	PRESET="srun4k"
	LOGIN_URL="${ORIGIN:-$REDIR}"
	HINT="检测到深澜 Srun 认证页（ac_id=${AC_ID}），已自动提取网关地址！点击一键填入后输入学号密码即可使用原生 C 签名引擎登录。"
elif printf '%s' "$SAMPLE" | grep -qiE 'eportal/index\.jsp|wlanuserip=|wlanacname=|ruijie'; then
	DETECTED="ruijie_eportal"
	LABEL="锐捷网页认证 (Ruijie ePortal)"
	REC_TAB="weblogin"
	PRESET="ruijie_eportal"
	LOGIN_URL="${ORIGIN:+${ORIGIN}/eportal/InterFace.do?method=login}"
	[ -n "$LOGIN_URL" ] || LOGIN_URL="$REDIR"
	HINT="检测到锐捷 ePortal 重定向参数（自动编码 queryString），点击一键填入并填写学号密码即可。"
elif printf '%s' "$SAMPLE" | grep -qiE 'drcom/login|0MKKey|DDDDD|Dr\.COM|dr1003'; then
	DETECTED="drcom_web"
	LABEL="Dr.COM 城市热点网页认证"
	REC_TAB="weblogin"
	PRESET="drcom_web"
	LOGIN_URL="${ORIGIN:+${ORIGIN}/drcom/login?callback=dr1003&DDDDD={{USER}}&upass={{PASS}}&0MKKey=123456&R1=0&R3=0&R6=0&para=00&v6ip=}"
	[ -n "$LOGIN_URL" ] || LOGIN_URL="$REDIR"
	HINT="检测到 Dr.COM 网页认证特征，已生成标准登录模板；若学校要求专用客户端也可切换到 Dr.COM (DogCom) 标签页。"
elif printf '%s' "$SAMPLE" | grep -qiE 'WISPAccessGatewayParam|<LoginURL>'; then
	DETECTED="wispr"
	LABEL="标准 WISPr XML 认证（天翼 / 飞Young）"
	REC_TAB="esurfing"
	PRESET="generic_wispr"
	LOGIN_URL="$REDIR"
	HINT="检测到标准 WISPr XML 认证页面，建议切换到「天翼 / 飞Young」标签页选择对应省区模板。"
fi

cat <<EOF
{
  "ok": true,
  "detected": "$(json_esc "$DETECTED")",
  "label": "$(json_esc "$LABEL")",
  "recommend_tab": "$(json_esc "$REC_TAB")",
  "preset": "$(json_esc "$PRESET")",
  "login_url": "$(json_esc "$LOGIN_URL")",
  "srun_ac_id": "$(json_esc "$AC_ID")",
  "redirect_url": "$(json_esc "$REDIR")",
  "http_code": "$(json_esc "$CODE")",
  "hint": "$(json_esc "$HINT")"
}
EOF
