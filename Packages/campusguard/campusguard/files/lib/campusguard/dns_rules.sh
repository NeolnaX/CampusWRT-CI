#!/bin/sh
# SPDX-License-Identifier: MIT
# Runtime DNS telemetry blocklist, campus DHCP DNS passthrough & DoH/AAAA hygiene (writes only to /tmp)

. /lib/functions.sh
. /lib/functions/network.sh

CG_DNS_CONF="/tmp/dnsmasq.d/campusguard.conf"
CG_DNS_MANAGED="/etc/campusguard/dns_managed"
CG_CUSTOM_GAME_DOMAINS="/etc/campusguard/custom_game_domains.list"

cg_apply_dns_rules() {
	local mode="$1"
	local telemetry="$2"
	local filter_aaaa="$3"
	local ntp_hijack="$4"
	local dpi_split="${5:-1}"
	local campus_dns_pass="${6:-1}"
	local wan_iface="${7:-wan}"
	local dns_upstream_mode="${8:-doh}"
	local block_httpdns="${9:-smart}"
	case "$block_httpdns" in
		strict|2) block_httpdns="strict" ;;
		0|off|false|no) block_httpdns="0" ;;
		*) block_httpdns="smart" ;;
	esac
	local block_pcdn="${10:-1}"
	local ipv6_guard="${11:-1}"
	local ipv6_nat66="${12:-0}"
	local changed_dhcp=0
	local changed_sys=0

	mkdir -p /tmp/dnsmasq.d

	if [ "$(uci -q get dhcp.@dnsmasq[0].confdir)" != "/tmp/dnsmasq.d" ]; then
		uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
		changed_dhcp=1
	fi

	local eff_filter_aaaa="$filter_aaaa"
	if [ "$ipv6_guard" = "0" ] && [ "$ipv6_nat66" = "1" ]; then
		eff_filter_aaaa="0"
	fi
	local cur_aaaa cur_https
	cur_aaaa="$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)"
	if [ "$cur_aaaa" != "$eff_filter_aaaa" ]; then
		uci set "dhcp.@dnsmasq[0].filter_aaaa=${eff_filter_aaaa}"
		changed_dhcp=1
	fi
	cur_https="$(uci -q get dhcp.@dnsmasq[0].filter_https)"
	if [ "$cur_https" != "0" ]; then
		uci set dhcp.@dnsmasq[0].filter_https='0'
		changed_dhcp=1
	fi

	if [ "$dns_upstream_mode" = "campus_dhcp" ]; then
		if [ -x /etc/init.d/https-dns-proxy ]; then
			/etc/init.d/https-dns-proxy stop >/dev/null 2>&1 || true
			/etc/init.d/https-dns-proxy disable >/dev/null 2>&1 || true
		fi
		if [ "$(uci -q get dhcp.@dnsmasq[0].noresolv)" != "0" ]; then
			uci set dhcp.@dnsmasq[0].noresolv='0'
			changed_dhcp=1
		fi
		local srv
		for srv in 127.0.0.1#5053 127.0.0.1#5054; do
			if uci -q get dhcp.@dnsmasq[0].server | grep -qw "$srv"; then
				uci -q del_list "dhcp.@dnsmasq[0].server=${srv}" || true
				changed_dhcp=1
			fi
		done
	else
		if [ -x /etc/init.d/https-dns-proxy ]; then
			# Reconcile /etc/config/https-dns-proxy directly from CampusGuard UCI so
			# luci-app-https-dns-proxy is unnecessary and CampusGuard is the single owner
			# of dnsmasq upstream + DoT/DoQ/HttpDNS firewall policy.
			local doh_preset p_url p_boot s_url s_boot
			doh_preset="$(uci -q get campusguard.main.doh_preset || echo cn_dual)"
			case "$doh_preset" in
				ali_only)
					p_url="https://223.5.5.5/dns-query"
					p_boot="223.5.5.5,223.6.6.6"
					s_url=""
					s_boot=""
					;;
				tencent_only)
					p_url="https://1.12.12.12/dns-query"
					p_boot="119.29.29.29,119.28.28.28"
					s_url=""
					s_boot=""
					;;
				cf_google)
					p_url="https://1.1.1.1/dns-query"
					p_boot="1.1.1.1,1.0.0.1"
					s_url="https://8.8.8.8/dns-query"
					s_boot="8.8.8.8,8.8.4.4"
					;;
				custom)
					p_url="$(uci -q get campusguard.main.doh_primary_url || echo https://223.5.5.5/dns-query)"
					p_boot="$(uci -q get campusguard.main.doh_primary_bootstrap || echo 223.5.5.5,223.6.6.6)"
					s_url="$(uci -q get campusguard.main.doh_secondary_url || true)"
					s_boot="$(uci -q get campusguard.main.doh_secondary_bootstrap || true)"
					[ -n "$p_url" ] || p_url="https://223.5.5.5/dns-query"
					[ -n "$p_boot" ] || p_boot="223.5.5.5,223.6.6.6"
					;;
				cn_dual|*)
					p_url="https://223.5.5.5/dns-query"
					p_boot="223.5.5.5,223.6.6.6"
					s_url="https://1.12.12.12/dns-query"
					s_boot="119.29.29.29,119.28.28.28"
					;;
			esac

			local doh_tmp="/tmp/campusguard-doh.uci.tmp"
			cat > "$doh_tmp" <<EOF

config main 'config'
	option canary_domains_icloud '0'
	option canary_domains_mozilla '0'
	option dnsmasq_config_update '-'
	option force_dns '0'
	option notrack_dns '1'
	option procd_trigger_wan6 '0'
	option user 'nobody'
	option group 'nogroup'
	option listen_addr '127.0.0.1'
	option force_ip_family 'auto'

config https-dns-proxy
	option resolver_url '${p_url}'
	option bootstrap_dns '${p_boot}'
	option listen_addr '127.0.0.1'
	option listen_port '5053'
	option user 'nobody'
	option group 'nogroup'
EOF
			if [ -n "$s_url" ]; then
				cat >> "$doh_tmp" <<EOF

config https-dns-proxy
	option resolver_url '${s_url}'
	option bootstrap_dns '${s_boot:-119.29.29.29,119.28.28.28}'
	option listen_addr '127.0.0.1'
	option listen_port '5054'
	option user 'nobody'
	option group 'nogroup'
EOF
			fi

			local doh_changed=0
			if [ ! -f /etc/config/https-dns-proxy ] || ! cmp -s "$doh_tmp" /etc/config/https-dns-proxy; then
				rm -f /tmp/.uci/https-dns-proxy
				mv -f "$doh_tmp" /etc/config/https-dns-proxy
				doh_changed=1
			else
				rm -f "$doh_tmp"
			fi

			if [ "$doh_changed" -eq 1 ]; then
				/etc/init.d/https-dns-proxy enable >/dev/null 2>&1 || true
				/etc/init.d/https-dns-proxy restart >/dev/null 2>&1 || true
			elif ! pidof https-dns-proxy >/dev/null 2>&1; then
				/etc/init.d/https-dns-proxy enable >/dev/null 2>&1 || true
				/etc/init.d/https-dns-proxy start >/dev/null 2>&1 || true
			fi

			# Explicitly wire dnsmasq upstream to active local https-dns-proxy listeners
			local want_ports="5053" cur_servers srv_item
			[ -n "$s_url" ] && want_ports="5053 5054"
			if [ "$(uci -q get dhcp.@dnsmasq[0].noresolv)" != "1" ]; then
				uci set dhcp.@dnsmasq[0].noresolv='1'
				changed_dhcp=1
			fi
			cur_servers="$(uci -q get dhcp.@dnsmasq[0].server || true)"
			for srv_item in $want_ports; do
				local ep="127.0.0.1#${srv_item}"
				if ! printf '%s\n' "$cur_servers" | grep -qw "$ep"; then
					uci add_list "dhcp.@dnsmasq[0].server=${ep}"
					changed_dhcp=1
				fi
			done
			if [ -z "$s_url" ] && printf '%s\n' "$cur_servers" | grep -qw "127.0.0.1#5054"; then
				uci -q del_list "dhcp.@dnsmasq[0].server=127.0.0.1#5054" || true
				changed_dhcp=1
			fi
		fi
	fi

	if [ "$telemetry" = "1" ] || [ "$block_httpdns" != "0" ] || [ "$block_pcdn" = "1" ] || [ "$dpi_split" = "1" ] || { [ "$dns_upstream_mode" = "doh" ] && [ "$campus_dns_pass" = "1" ]; }; then
		local tmpf="/tmp/campusguard-dns.tmp"
		: > "$tmpf"
		if [ "$telemetry" = "1" ]; then
			cat >> "$tmpf" <<'EOF'
# CampusGuard anti-telemetry & sharing-probe blocklist
address=/android.bugly.qq.com/0.0.0.0
address=/ios.bugly.qq.com/0.0.0.0
address=/rqd.uu.qq.com/0.0.0.0
address=/otheve.beacon.qq.com/0.0.0.0
address=/astrategy.beacon.qq.com/0.0.0.0
address=/h.trace.qq.com/0.0.0.0
address=/mobilelog.upqzfile.com/0.0.0.0
address=/dig.bdurl.net/0.0.0.0
address=/hmma.baidu.com/0.0.0.0
address=/log.snssdk.com/0.0.0.0
address=/mon.snssdk.com/0.0.0.0
address=/data.mistat.xiaomi.com/0.0.0.0
address=/metrics.data.hicloud.com/0.0.0.0
address=/opaddin.example/0.0.0.0
address=/btrace.qq.com/0.0.0.0
address=/rs1.qq.com/0.0.0.0
address=/rs2.qq.com/0.0.0.0
address=/ts1.qq.com/0.0.0.0
address=/ts2.qq.com/0.0.0.0
address=/epdg.epc.mnc011.mcc460.pub.3gppnetwork.org/0.0.0.0
server=/in-addr.arpa/
server=/ip6.arpa/
server=/ipv4only.arpa/
EOF
			if [ "$mode" = "single_mb" ]; then
				cat >> "$tmpf" <<'EOF'
address=/www.msftncsi.com/131.107.255.255
address=/dns.msftncsi.com/131.107.255.255
address=/www.msftconnecttest.com/2.19.198.170
EOF
			fi
		fi

		if [ "$block_httpdns" != "0" ]; then
			cat >> "$tmpf" <<'EOF'
# CampusGuard App HttpDNS & iCloud Private-Relay guard (NXDOMAIN forces apps back to router dnsmasq)
address=/mask.icloud.com/
address=/mask-h2.icloud.com/
# App proprietary HttpDNS SDK endpoints
address=/httpdns.aliyuncs.com/
address=/httpdns-api.aliyuncs.com/
address=/httpdns.danuoyi.tbcache.com/
address=/httpdns.alicdn.com/
address=/httpdns.baidu.com/
address=/httpsdns.baidu.com/
address=/httpdns.baidubce.com/
address=/httpdns.bcelive.com/
address=/httpdns.volcengineapi.com/
address=/httpdns.n.netease.com/
address=/httpdns.music.163.com/
address=/httpdns.bilivideo.com/
address=/httpdns.meituan.com/
address=/httpdns.jd.com/
address=/httpdns.c.cdnhwc2.com/
address=/kuaishou.httpdns.pro/
address=/httpdns.mi.com/
address=/httpdns.cal.miui.com/
address=/httpdns.platform.dbankcloud.com/
address=/httpdns.push.oppomobile.com/
address=/httpdns.ocloud.oppomobile.com/
address=/httpdns.vivo.com.cn/
EOF
			if [ "$block_httpdns" = "strict" ]; then
				cat >> "$tmpf" <<'EOF'
# Strict mode: also block browser/client public DoH/DoT bootstrap domains
address=/use-application-dns.net/
address=/dns.google/
address=/dns.google.com/
address=/cloudflare-dns.com/
address=/one.one.one.one/
address=/mozilla.cloudflare-dns.com/
address=/dns.quad9.net/
address=/dns.adguard.com/
address=/dns.adguard-dns.com/
address=/doh.opendns.com/
address=/dns.nextdns.io/
address=/dns.alidns.com/
address=/doh.pub/
address=/sm2.doh.pub/
address=/dot.pub/
address=/dns.pub/
address=/doh.360.cn/
EOF
			fi
		fi

		if [ "$block_pcdn" = "1" ]; then
			cat >> "$tmpf" <<'EOF'
# CampusGuard background PCDN / P2P upload tracker guard (prevents abnormal high-concurrency UDP bans & keeps live streams on clean edge CDNs)
address=/szbdyd.com/
address=/xycdn.com/
address=/onethingpcs.com/
address=/mcdn.bilivideo.cn/
address=/mcdn.bilivideo.com/
address=/pcdn.bilivideo.cn/
address=/pcdn.bilivideo.com/
address=/p2p.bilivideo.com/
address=/p2p.douyucdn.cn/
address=/pcdn.douyucdn.cn/
address=/p2p.douyu.com/
address=/p2p.qq.com/
address=/p2p.huya.com/
address=/pcdn.huya.com/
address=/vcloud-p2p.com/
address=/p2p.kuaishou.com/
address=/pcdn.yximgs.com/
address=/pcdn.xmcdn.com/
address=/stun.hitv.com/
address=/p2p.baidubce.com/
EOF
		fi

		if [ "$dpi_split" = "1" ]; then
			cat >> "$tmpf" <<'EOF'
# CampusGuard DPI-style nftset traffic classification (mirrors dpimark.ko)
# 1. Game patch/resource CDNs, storefronts, anti-cheat & game servers -> bypass UARF NFQUEUE & fast-path flowtable (L3 TTL/IPID stays active)
nftset=/down.qq.com/down-update.qq.com/downv6.qq.com/dldir1.qq.com/dnet.mb.qq.com/dlied1.qq.com/dlied6.qq.com/4#inet#campusguard#game_cdn_ips
nftset=/dlied1.myapp.com/dlied4.myapp.com/dlied5.myapp.com/dlied5sdk.myapp.com/sqdd.myapp.com/tcdn.qq.com/cdn-go.cn/4#inet#campusguard#game_cdn_ips
nftset=/gcloudsdk.com/gcloud.qq.com/gcloudcs.com/gcloudsvcs.com/gcld.qq.com/smoba.qq.com/pvp.qq.com/sgame.qq.com/sgameglobal.com/msdk.qq.com/itop.qq.com/puffer.qq.com/dolphin.qq.com/tcdnos.com/igame.qq.com/ingame.qq.com/tgpa.qq.com/4#inet#campusguard#game_cdn_ips
nftset=/wegame.com/wegame.com.cn/tgp.qq.com/rail.qq.com/game.qq.com/qt.qq.com/ptlogin2.qq.com/4#inet#campusguard#game_cdn_ips
nftset=/anticheatexpert.com/gamesafe.qq.com/ace.qq.com/tguard.qq.com/tp.qq.com/pvp.ingame.qq.com/val.qq.com/valorant.qq.com/val-api.qq.com/4#inet#campusguard#game_cdn_ips
nftset=/biligame.net/biligame.com/manjuu.com/biliapi.net/4#inet#campusguard#game_cdn_ips
nftset=/steamcontent.com/steamstatic.com/steamgames.com/steampowered.com/steamcommunity.com/valve.net/steamserver.net/4#inet#campusguard#game_cdn_ips
nftset=/mihoyo.com/yuanshen.com/hoyoverse.com/starrails.com/zenlesszonezero.com/mhyurl.cn/4#inet#campusguard#game_cdn_ips
nftset=/hypergryph.com/kurogames.com/nie.netease.com/gdl.netease.com/papegames.com/lilithgames.com/seasungames.com/4#inet#campusguard#game_cdn_ips
nftset=/perfectworld.com/pwrd.com/taptap.cn/taptap.com/4399.com/4#inet#campusguard#game_cdn_ips
nftset=/riotgames.com/riotgames.net/riotcdn.net/pvp.net/rgpub.io/lolesports.com/playvalorant.com/valorant.com/rdatas.com/vivox.com/4#inet#campusguard#game_cdn_ips
nftset=/epicgames.com/epicgames.dev/unrealengine.com/easy.ac/4#inet#campusguard#game_cdn_ips
nftset=/battle.net/blizzard.com/battlenet.com.cn/blzstatic.cn/4#inet#campusguard#game_cdn_ips
nftset=/ea.com/origin.com/ubisoft.com/ubi.com/rockstargames.com/battleye.com/4#inet#campusguard#game_cdn_ips
nftset=/playstation.net/playstation.com/sonyentertainmentnetwork.com/xboxlive.com/xbox.com/nintendo.net/nintendo.com/nintendowifi.net/4#inet#campusguard#game_cdn_ips
# 2. High-risk telemetry / PCDN probe UDP endpoints -> DROP in forward_guard
nftset=/udpolimenew.baidu.com/smw.ssad.qq.com/mi.gdt.qq.com/4#inet#campusguard#dpi_drop_udp_ips
# 2b. Live-streaming & video CDN acceleration -> marked 0x01000000 for CampusQoS P1-Media anti-stutter lane (keeps UARF UA safety intact)
nftset=/live-play.acgvideo.com/bilivideo.com/bilivideo.cn/bilivideo.net/hdslb.com/acgvideo.com/4#inet#campusguard#live_cdn_ips
nftset=/douyucdn.cn/douyucdn2.cn/douyucdn3.cn/huya.com/msstatic.com/hycdn.cn/4#inet#campusguard#live_cdn_ips
nftset=/douyinliving.com/bytefcdn.com/ibytedtos.com/zjcdn.com/kwimgs.com/yximgs.com/ttvnw.net/googlevideo.com/4#inet#campusguard#live_cdn_ips
EOF
			if [ "$mode" = "dual_split" ]; then
				cat >> "$tmpf" <<'EOF'
# 3. Dual-WAN OS & PC game pinning (prevents cross-OS leakage & VAL 5 dual-IP kicks on PC games)
nftset=/msftconnecttest.com/msftncsi.com/windowsupdate.com/update.microsoft.com/dl.delivery.mp.microsoft.com/officecdn.microsoft.com/4#inet#campusguard#pc_only_ips
nftset=/val.qq.com/valorant.qq.com/val-api.qq.com/wegame.com/wegame.com.cn/anticheatexpert.com/gamesafe.qq.com/ace.qq.com/riotgames.com/riotgames.net/riotcdn.net/pvp.net/rgpub.io/playvalorant.com/valorant.com/vivox.com/4#inet#campusguard#pc_only_ips
nftset=/icloud.com/apple.com/miui.com/hicloud.com/heytapmobi.com/heytapmobile.com/vivo.com.cn/samsungcloud.com/4#inet#campusguard#mobile_only_ips
EOF
			fi
			if [ -f "$CG_CUSTOM_GAME_DOMAINS" ]; then
				while IFS= read -r dom; do
					dom="$(printf '%s' "$dom" | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')"
					[ -n "$dom" ] || continue
					printf '%s' "$dom" | grep -qE '^[A-Za-z0-9.-]+$' || continue
					echo "nftset=/${dom}/4#inet#campusguard#game_cdn_ips" >> "$tmpf"
				done < "$CG_CUSTOM_GAME_DOMAINS"
			fi

			_cg_emit_uci_game_dom() {
				local dom="$1"
				dom="$(printf '%s' "$dom" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
				[ -n "$dom" ] || return 0
				printf '%s' "$dom" | grep -qE '^[A-Za-z0-9.-]+$' || return 0
				echo "nftset=/${dom}/4#inet#campusguard#game_cdn_ips" >> "$tmpf"
			}
			_cg_emit_uci_drop_dom() {
				local dom="$1"
				dom="$(printf '%s' "$dom" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
				[ -n "$dom" ] || return 0
				printf '%s' "$dom" | grep -qE '^[A-Za-z0-9.-]+$' || return 0
				echo "nftset=/${dom}/4#inet#campusguard#dpi_drop_udp_ips" >> "$tmpf"
			}
			config_load campusguard
			config_list_foreach main custom_game_domains _cg_emit_uci_game_dom
			config_list_foreach main custom_drop_udp_domains _cg_emit_uci_drop_dom
		fi

		if [ "$dns_upstream_mode" = "doh" ] && [ "$campus_dns_pass" = "1" ]; then
			local wan_dns_list="" valid_dns="" d_ip
			network_flush_cache
			network_get_dnsserver wan_dns_list "$wan_iface" 2>/dev/null || true
			if [ -z "$wan_dns_list" ] && [ -r /tmp/resolv.conf.d/resolv.conf.auto ]; then
				wan_dns_list="$(awk '/^nameserver[[:space:]]+/ {print $2}' /tmp/resolv.conf.d/resolv.conf.auto)"
			fi
			for d_ip in $wan_dns_list; do
				printf '%s' "$d_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || continue
				case "$d_ip" in 127.*|0.*) continue ;; esac
				valid_dns="$valid_dns $d_ip"
			done
			if [ -n "$valid_dns" ]; then
				echo "# CampusGuard WAN DHCP DNS passthrough & private-IP rebind exemption (keeps school portal & intranet resolvable under DoH)" >> "$tmpf"
				echo "rebind-domain-ok=/edu.cn/drcom.cn/srun.com/ruijie.com.cn/eportal.cn/msftncsi.com/msftconnecttest.com/xunyou.mobi/" >> "$tmpf"
				for d_ip in $valid_dns; do
					for c_dom in edu.cn drcom.cn srun.com ruijie.com.cn eportal.cn; do
						echo "server=/${c_dom}/${d_ip}" >> "$tmpf"
					done
				done
				# Auto-detect DHCP Option 15 search/domain suffixes issued by school DHCP
				local rfile search_doms s_dom
				for rfile in /tmp/resolv.conf.d/resolv.conf.auto /tmp/resolv.conf.auto; do
					[ -r "$rfile" ] || continue
					search_doms="$(awk '/^(search|domain)[[:space:]]+/ {for(i=2;i<=NF;i++) print $i}' "$rfile" | sort -u)"
					for s_dom in $search_doms; do
						s_dom="$(printf '%s' "$s_dom" | sed 's/^\*\.//; s/\.$//')"
						case "$s_dom" in ""|lan|local|localdomain|arpa|home.arpa) continue ;; esac
						printf '%s' "$s_dom" | grep -qE '^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' || continue
						echo "rebind-domain-ok=/${s_dom}/" >> "$tmpf"
						for d_ip in $valid_dns; do
							echo "server=/${s_dom}/${d_ip}" >> "$tmpf"
						done
					done
				done
				_cg_emit_uci_campus_dom() {
					local dom="$1" ip_item
					dom="$(printf '%s' "$dom" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
					[ -n "$dom" ] || return 0
					printf '%s' "$dom" | grep -qE '^[A-Za-z0-9.-]+$' || return 0
					echo "rebind-domain-ok=/${dom}/" >> "$tmpf"
					for ip_item in $valid_dns; do
						echo "server=/${dom}/${ip_item}" >> "$tmpf"
					done
				}
				config_load campusguard
				config_list_foreach main custom_campus_domains _cg_emit_uci_campus_dom
			fi
		else
			# Even under campus_dhcp mode, allow RFC 1918 replies for campus portals & NCSI probes
			echo "rebind-domain-ok=/edu.cn/drcom.cn/srun.com/ruijie.com.cn/eportal.cn/msftncsi.com/msftconnecttest.com/xunyou.mobi/" >> "$tmpf"
		fi

		if [ ! -f "$CG_DNS_CONF" ] || ! cmp -s "$tmpf" "$CG_DNS_CONF"; then
			mv -f "$tmpf" "$CG_DNS_CONF"
			changed_dhcp=1
		else
			rm -f "$tmpf"
		fi
	else
		if [ -f "$CG_DNS_CONF" ]; then
			rm -f "$CG_DNS_CONF"
			changed_dhcp=1
		fi
	fi

	if [ "$changed_dhcp" -eq 1 ]; then
		uci commit dhcp
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
	fi
	mkdir -p /etc/campusguard 2>/dev/null || true
	printf '%s\n' "$dns_upstream_mode" > "$CG_DNS_MANAGED" 2>/dev/null || true

	# Enable local NTP server and strip default *.openwrt.pool.ntp.org fingerprint
	if [ "$ntp_hijack" = "1" ]; then
		if [ "$(uci -q get system.ntp.enable_server)" != "1" ]; then
			uci set system.ntp.enable_server='1'
			changed_sys=1
		fi
		local cur_ntp
		cur_ntp="$(uci -q get system.ntp.server)"
		if printf '%s' "$cur_ntp" | grep -q 'openwrt\.pool\.ntp\.org'; then
			uci -q delete system.ntp.server
			uci add_list system.ntp.server='time.windows.com'
			uci add_list system.ntp.server='cn.pool.ntp.org'
			uci add_list system.ntp.server='ntp.aliyun.com'
			uci add_list system.ntp.server='ntp.tencent.com'
			changed_sys=1
		fi
	fi

	if [ "$changed_sys" -eq 1 ]; then
		uci commit system
		/etc/init.d/sysntpd restart >/dev/null 2>&1 || true
	fi
}

cg_clear_dns_rules() {
	local changed_dhcp=0
	local removed_doh=0
	local was_managed=0

	[ -f "$CG_DNS_MANAGED" ] && was_managed=1

	if [ -f "$CG_DNS_CONF" ]; then
		rm -f "$CG_DNS_CONF"
		changed_dhcp=1
	fi

	# Restore dnsmasq upstream & AAAA resolution only if CampusGuard managed them
	# (or legacy 127.0.0.1#5053/5054 DoH entries are still present in UCI).
	local cur_servers srv
	cur_servers="$(uci -q get dhcp.@dnsmasq[0].server || true)"
	for srv in 127.0.0.1#5053 127.0.0.1#5054; do
		if printf '%s\n' "$cur_servers" | grep -qw "$srv"; then
			uci -q del_list "dhcp.@dnsmasq[0].server=${srv}" || true
			removed_doh=1
			changed_dhcp=1
		fi
	done

	local managed_mode=""
	[ -f "$CG_DNS_MANAGED" ] && managed_mode="$(cat "$CG_DNS_MANAGED" 2>/dev/null || true)"

	if [ "$removed_doh" -eq 1 ] || [ "$was_managed" -eq 1 ]; then
		if [ "$removed_doh" -eq 1 ] || [ "$managed_mode" = "doh" ]; then
			if [ -x /etc/init.d/https-dns-proxy ]; then
				/etc/init.d/https-dns-proxy stop >/dev/null 2>&1 || true
				/etc/init.d/https-dns-proxy disable >/dev/null 2>&1 || true
			fi
			if [ "$(uci -q get dhcp.@dnsmasq[0].noresolv || echo 0)" = "1" ]; then
				uci set dhcp.@dnsmasq[0].noresolv='0'
				changed_dhcp=1
			fi
		fi
		if [ "$(uci -q get dhcp.@dnsmasq[0].filter_aaaa || echo 0)" = "1" ]; then
			uci set dhcp.@dnsmasq[0].filter_aaaa='0'
			changed_dhcp=1
		fi
	elif [ -x /etc/init.d/https-dns-proxy ] && [ "$(uci -q get https-dns-proxy.config.dnsmasq_config_update 2>/dev/null || true)" = "-" ]; then
		# Catch keep-settings sysupgrade where S20https-dns-proxy was re-enabled by the new image
		# even though CampusGuard was already disabled and CG_DNS_MANAGED was previously cleared.
		if pidof https-dns-proxy >/dev/null 2>&1 || /etc/init.d/https-dns-proxy enabled 2>/dev/null; then
			/etc/init.d/https-dns-proxy stop >/dev/null 2>&1 || true
			/etc/init.d/https-dns-proxy disable >/dev/null 2>&1 || true
		fi
	fi

	rm -f "$CG_DNS_MANAGED" 2>/dev/null || true

	if [ "$changed_dhcp" -eq 1 ]; then
		uci commit dhcp
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
	fi
}
