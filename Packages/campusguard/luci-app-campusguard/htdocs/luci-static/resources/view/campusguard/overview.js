'use strict';
'require view';
'require form';
'require rpc';
'require poll';
'require campusguard.ui as cgui';

var callStatus = rpc.declare({
	object: 'luci.campusguard',
	method: 'status',
	expect: {}
});

var callStats = rpc.declare({
	object: 'luci.campusguard.stats',
	method: 'get',
	expect: {}
});

function fmtNum(n) {
	n = Number(n) || 0;
	if (n >= 1e6) return (n / 1e6).toFixed(2) + 'M';
	if (n >= 1e4) return (n / 1e3).toFixed(1) + 'K';
	return Math.round(n).toLocaleString();
}

function modeText(m) {
	if (m === 'dual_split') return '双终端智能分流';
	if (m === 'single_mb') return '单终端 · Android';
	return '单终端 · Windows PC';
}

return view.extend({
	load: function() {
		return Promise.all([
			callStatus().catch(function() { return {}; }),
			callStats().catch(function() { return {}; })
		]);
	},

	render: function(loaded) {
		cgui.injectCss();
		var st = loaded[0] || {};
		var tel = loaded[1] || {};
		var m, s, o;

		var renderStatusCards = function(cur, t) {
			var uarfOn = cur.uarf_running == 1;
			var ebpfOn = cur.ebpf_tc_active == 1;
			var nftOn = cur.nft_campusguard == 1;
			var fm = cur.flow_offload_mode || 'strict';
			var fmLabel = fm === 'selective_hw' ? '选择性硬件 PPE' : (fm === 'selective_sw' ? '选择性软件流表' : (fm === 'passthrough' ? '不干预' : '严格软件栈'));

			var tot = (t && t.uarf && t.uarf.totals) || {};
			var nc = (t && t.nft && t.nft.counters) || {};
			var uaCnt = Number(tot.ua_rewritten) || 0;
			var ipidCnt = Number(tot.ipid_zeroed) || 0;
			var ttlCnt = (nc.cg_ttl && nc.cg_ttl.p) ? Number(nc.cg_ttl.p) : 0;

			return E('div', { 'class': 'cw-page' }, [
				E('div', { 'class': 'cw-hero' }, [
					E('div', {}, [
						E('div', { 'class': 'cw-hero-title' }, _('CampusGuard 防检测策略中心')),
						E('p', { 'class': 'cw-hero-desc' }, _('基于 UARF (Rust 多核 NFQUEUE + Aya eBPF TCX) 与 nftables 的校园网全栈防检测引擎，支持单终端全伪装与双终端智能分流。'))
					]),
					E('div', { 'class': 'cw-hero-actions' }, [
						cgui.pill(uarfOn && nftOn ? 'ok' : 'warn', uarfOn && nftOn ? (ebpfOn ? '防检测生效中 · eBPF TCX' : '防检测生效中 · NFQUEUE') : '部分引擎未就绪'),
						E('a', {
							'class': 'cbi-button cbi-button-action',
							'href': L.url('admin', 'services', 'campusguard', 'stats')
						}, _('实时数据看板 →'))
					])
				]),
				E('div', { 'class': 'cw-grid' }, [
					cgui.kpi(
						_('核心引擎与内核'),
						uarfOn ? _('运行正常') : _('未运行'),
						'%s · Linux %s · BBR(%s) · NFQ=%s'.format(cur.arch || '-', cur.kernel || '-', cur.sysctl_cc || '-', cur.nfq_bound || 0),
						uarfOn ? 'ok' : 'err',
						ebpfOn ? 'eBPF 在线' : '纯 NFQ'
					),
					cgui.kpi(
						_('当前伪装模式'),
						modeText(cur.mode),
						'PC WAN: %s (%s)%s'.format(
							cur.wan_pc_dev || '-', cur.wan_pc_ip || '-',
							cur.wan_mb_dev && cur.wan_mb_dev !== 'none' ? (' · MB: ' + cur.wan_mb_dev) : ''
						),
						'info',
						fmLabel
					),
					cgui.kpi(
						_('DHCP 客户端指纹'),
						cur.dhcp_vendorid || '未伪装',
						'主机名: %s · Opt55: %s'.format(cur.dhcp_hostname || '-', cur.dhcp_reqopts ? '已注入' : '默认'),
						'purple',
						nftOn ? 'nft 已加载' : 'nft 未加载'
					),
					cgui.kpi(
						_('实时拦截与改写'),
						fmtNum(uaCnt) + ' UA',
						'IPID=0: %s · TTL归一化: %s'.format(fmtNum(ipidCnt), fmtNum(ttlCnt)),
						'ok',
						'点击右上角看详表'
					)
				])
			]);
		};

		var statusHost = E('div', { 'id': 'cg-overview-status' }, [
			renderStatusCards(st, tel)
		]);

		poll.add(function() {
			if (document.hidden) return Promise.resolve();
			return Promise.all([
				callStatus().catch(function() { return {}; }),
				callStats().catch(function() { return {}; })
			]).then(function(res) {
				statusHost.innerHTML = '';
				statusHost.appendChild(renderStatusCards(res[0] || {}, res[1] || {}));
			});
		}, 5);

		m = new form.Map('campusguard');

		s = m.section(form.NamedSection, 'main', 'main');
		s.anonymous = true;
		s.render = function() {
			return statusHost;
		};

		/* 科学分组的 5 大核心策略标签 */
		s = m.section(form.NamedSection, 'main', 'main', _('一、核心防检测策略'));
		s.tab('basic', _('基础与加速'));
		s.tab('l3l4', _('L3/L4 协议栈伪装'));
		s.tab('ua_dpi', _('UA 改写与 DPI 抗检测'));
		s.tab('proto', _('DNS / 泄漏防护 / 游戏分流'));
		s.tab('dhcp', _('DHCP 指纹'));

		/* Tab 1: 基础与加速 */
		o = s.taboption('basic', form.Flag, 'enabled', _('启用 CampusGuard'),
			_('总开关：开启后自动编排 nftables、UARF (ua2f-rs)、eBPF TCX 与 DHCP 伪装。'));
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'mode', _('防检测工作模式'));
		o.value('single_pc', _('单终端伪装 - Windows PC（TTL 128 + PC UA + Win DHCP，推荐默认）'));
		o.value('single_mb', _('单终端伪装 - Android 手机（TTL 64 + Mobile UA + Android DHCP）'));
		o.value('dual_split', _('双终端智能分流（PC→WAN1 TTL128 / 手机→WAN2 TTL64）'));

		o = s.taboption('basic', form.Flag, 'ebpf_offload', _('启用 Aya eBPF TCX 内核快路径'),
			_('Linux 5.15+ 内核态线速处理 IPID=0 / TCP Window / 空包直通，可将 CPU 占用降至 1%–3%（x86_64 与 ARM64 通用）。'));
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'flow_offload_mode', _('硬件加速 / Flow Offloading 兼容模式'),
			_('选择性卸载仅加速已验证的非 HTTP 大流量与游戏 CDN，并自动对齐软件栈出口 TTL 至 127/63；严格校园网建议保持默认的“严格防检测”。'));
		o.value('strict', _('严格防检测（关闭全局流卸载，全量走 eBPF/nftables，最稳妥）'));
		o.value('selective_hw', _('智能选择性硬件卸载（兼容 MTK PPE 与高通 qca_ppe，仅加速大流量/游戏）'));
		o.value('selective_sw', _('智能选择性软件卸载（适用于 X86 / Rockchip 等无 PPE 平台）'));
		o.value('passthrough', _('不干预（跟随系统防火墙 Flow Offloading / NSS 设置）'));
		o.default = 'strict';

		o = s.taboption('basic', form.Value, 'flow_offload_min_bytes', _('选择性卸载触发阈值（字节）'),
			_('非 HTTP 加密流超过该字节数后再交由硬件/软件 flowtable 接管（默认 524288 = 512 KB）；游戏 CDN 命中后即时卸载。'));
		o.datatype = 'uinteger';
		o.default = '524288';
		o.depends('flow_offload_mode', 'selective_hw');
		o.depends('flow_offload_mode', 'selective_sw');

		/* Tab 2: L3/L4 协议栈伪装 */
		o = s.taboption('l3l4', form.Flag, 'ttl_enabled', _('统一出口 TTL / Hop Limit'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Value, 'ttl_value', _('单终端目标 TTL'),
			_('Windows 默认 128，Android/Linux/iOS 默认 64。'));
		o.datatype = 'range(1,255)';
		o.default = '128';
		o.depends({ ttl_enabled: '1', mode: 'single_pc' });
		o.depends({ ttl_enabled: '1', mode: 'single_mb' });

		o = s.taboption('l3l4', form.Flag, 'tracert_passthrough', _('放行 Tracert 探测包（保留 TTL <= 32）'));
		o.rmempty = false;
		o.depends('ttl_enabled', '1');

		o = s.taboption('l3l4', form.Flag, 'ipid_enabled', _('IPID 归一化（RFC 6864 清零）'),
			_('消除多设备共享出口时 IP Identification 自增序列分叉特征。'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Flag, 'tcpts_strip', _('清除 TCP Timestamps（防止时钟偏移检测）'),
			_('消除多台内网设备不同开机时间与晶振频率导致的 TCP 时间戳指纹。'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Flag, 'tcpwin_norm', _('TCP 初始窗口归一化'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Flag, 'dscp_zero', _('出站 DSCP 归零（CS0）'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Flag, 'icmp_filter', _('拦截 ICMP Unreachable / Redirect 泄漏'));
		o.rmempty = false;

		o = s.taboption('l3l4', form.Flag, 'icmp_drop_low_ttl', _('严格模式：丢弃 LAN 低 TTL (TTL<70) Ping 包'),
			_('单端伪装 Windows PC 时可选开启，防止手机/Linux 的 Ping 暴露低 TTL 特征。'));
		o.rmempty = false;

		/* Tab 3: UA 改写与 DPI 抗检测 */
		o = s.taboption('ua_dpi', form.Flag, 'ua_enabled', _('启用 HTTP User-Agent 流式改写 (UARF)'),
			_('原地等长改写明文 HTTP User-Agent；对 443 及无畏契约/Steam 等加密/游戏端口自动免排队直通。'));
		o.rmempty = false;

		o = s.taboption('ua_dpi', form.ListValue, 'ua_mode', _('UA 替换策略'));
		o.value('custom', _('自定义终端 UA 模板（等长原地替换，兼顾网页兼容性）'));
		o.value('f_fill', _('等长 \'F\' 零指纹填充（推荐防特征）'));
		o.depends('ua_enabled', '1');

		o = s.taboption('ua_dpi', form.Value, 'pc_ua', _('PC 端伪装 User-Agent'));
		o.depends({ ua_enabled: '1', ua_mode: 'custom' });

		o = s.taboption('ua_dpi', form.Value, 'mb_ua', _('移动端伪装 User-Agent'));
		o.depends({ ua_enabled: '1', ua_mode: 'custom' });

		o = s.taboption('ua_dpi', form.Value, 'uarf_queues', _('NFQUEUE 工作队列数'),
			_('建议设为路由器 CPU 核心数（默认 4）；双终端模式下按主/副口均分。'));
		o.datatype = 'range(1,16)';
		o.default = '4';

		o = s.taboption('ua_dpi', form.ListValue, 'nfq_fail_open', _('NFQUEUE 重载容错策略'));
		o.value('1', _('不断网优先（队列繁忙/重载时 bypass 放行，默认推荐）'));
		o.value('0', _('严格零泄漏（队列未就绪时丢弃明文包，绝不漏出原始 UA）'));
		o.default = '1';

		o = s.taboption('ua_dpi', form.Flag, 'desync_reorder', _('DPI 抗检测：首包乱序分片 (desync_reorder)'),
			_('将首包 TCP 载荷拆分为两段并乱序发送以绕过旁路 DPI 深度包识别。注：高竞技游戏对延迟敏感，无强 DPI 阻断时建议关闭。'));
		o.rmempty = false;

		o = s.taboption('ua_dpi', form.Flag, 'desync_inject', _('DPI 抗检测：低 TTL 伪包注入 (desync_inject)'),
			_('在回复 SYN-ACK 时注入低 TTL 错校验和伪包迷惑旁路 DPI。'));
		o.rmempty = false;

		o = s.taboption('ua_dpi', form.Value, 'desync_inject_ttl', _('伪包注入 TTL (1-8)'));
		o.datatype = 'range(1,8)';
		o.default = '3';
		o.depends('desync_inject', '1');

		o = s.taboption('ua_dpi', form.Value, 'desync_ports', _('DPI Desync 作用端口（逗号分隔）'));
		o.default = '80,443';
		o.depends('desync_reorder', '1');
		o.depends('desync_inject', '1');

		/* Tab 4: DNS / 泄漏防护 / 游戏分流 */
		o = s.taboption('proto', form.ListValue, 'dns_upstream_mode', _('DNS 上游解析模式'),
			_('内置托管 https-dns-proxy（DoH 加密上游），无需额外配置独立的 HTTPS DNS 代理页面；若学校有大量非 .edu.cn 的冷门内网域名，可切为“校内兼容模式”。'));
		o.value('doh', _('DoH 隐私分流（公网走加密 DoH，校园域名直连校内 DNS）'));
		o.value('campus_dhcp', _('校内兼容模式（全部直连学校 DHCP DNS，冷门内网全兼容）'));
		o.default = 'doh';

		o = s.taboption('proto', form.ListValue, 'doh_preset', _('DoH 加密上游预设（内置托管）'),
			_('由 CampusGuard 直接托管 https-dns-proxy 双实例（127.0.0.1:5053 / 5054），并统一接管 53/853 防泄漏策略。'));
		o.value('cn_dual', _('阿里 223.5.5.5 + 腾讯 1.12.12.12 双活（国内推荐）'));
		o.value('ali_only', _('仅阿里 DoH (https://223.5.5.5/dns-query)'));
		o.value('tencent_only', _('仅腾讯 DoH (https://1.12.12.12/dns-query)'));
		o.value('cf_google', _('Cloudflare 1.1.1.1 + Google 8.8.8.8（海外/教育网）'));
		o.value('custom', _('自定义主/备 DoH 服务器'));
		o.default = 'cn_dual';
		o.depends('dns_upstream_mode', 'doh');

		o = s.taboption('proto', form.Value, 'doh_primary_url', _('主 DoH 解析地址（监听 5053）'));
		o.default = 'https://223.5.5.5/dns-query';
		o.placeholder = 'https://223.5.5.5/dns-query';
		o.depends({ dns_upstream_mode: 'doh', doh_preset: 'custom' });

		o = s.taboption('proto', form.Value, 'doh_primary_bootstrap', _('主 DoH Bootstrap DNS'));
		o.default = '223.5.5.5,223.6.6.6';
		o.placeholder = '223.5.5.5,223.6.6.6';
		o.depends({ dns_upstream_mode: 'doh', doh_preset: 'custom' });

		o = s.taboption('proto', form.Value, 'doh_secondary_url', _('备 DoH 解析地址（监听 5054，留空则仅启用单实例）'));
		o.default = 'https://1.12.12.12/dns-query';
		o.placeholder = 'https://1.12.12.12/dns-query';
		o.depends({ dns_upstream_mode: 'doh', doh_preset: 'custom' });

		o = s.taboption('proto', form.Value, 'doh_secondary_bootstrap', _('备 DoH Bootstrap DNS'));
		o.default = '119.29.29.29,119.28.28.28';
		o.placeholder = '119.29.29.29,119.28.28.28';
		o.depends({ dns_upstream_mode: 'doh', doh_preset: 'custom' });

		o = s.taboption('proto', form.Flag, 'dns_campus_passthrough', _('自动放行校园/认证域名走校内 DNS'),
			_('自动读取 WAN DHCP 下发的校内 DNS 与搜索域，将 *.edu.cn 与认证域名直连校内解析。'));
		o.rmempty = false;
		o.depends('dns_upstream_mode', 'doh');

		o = s.taboption('proto', form.DynamicList, 'custom_campus_domains', _('自定义校内直连域名'),
			_('若学校认证页或教务网非 .edu.cn 域名，可在此添加（如 nnlgxy.cn）。'));
		o.placeholder = 'nnlgxy.cn';
		o.depends({ dns_upstream_mode: 'doh', dns_campus_passthrough: '1' });

		o = s.taboption('proto', form.Flag, 'dns_hijack', _('劫持局域网 UDP/53 到本机 dnsmasq'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'dns_block_tcp53', _('阻断局域网明文 TCP/53 绕行'));
		o.rmempty = false;

		o = s.taboption('proto', form.ListValue, 'dns_block_httpdns', _('App HttpDNS 与公共 DoH 策略'),
			_('推荐「智能分层」：拦截手机 App 专有/明文 HTTP-DNS（防埋点绕过 dnsmasq），同时放行标准加密 DoH/DoT（443/853），避免电脑/手机开代理软件（Bettbox/Clash/Sing-Box）时国内直连 DNS 超时。'));
		o.value('smart', _('智能分层（推荐：拦截 App HTTP-DNS，放行标准加密 DoH/DoT）'));
		o.value('strict', _('严格全量（同时阻断公共 DoH 443 与 DoT/DoQ 853）'));
		o.value('0', _('关闭（不拦截 HTTP-DNS / DoH）'));
		o.default = 'smart';
		o.cfgvalue = function(section_id) {
			var v = this.super('cfgvalue', [section_id]);
			if (v === '1' || !v) return 'smart';
			if (v === '2') return 'strict';
			return v;
		};

		o = s.taboption('proto', form.Flag, 'dns_telemetry_block', _('屏蔽多设备特征与埋点域名'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'block_pcdn', _('屏蔽后台 PCDN / P2P 偷跑上传域名'),
			_('默认开启。防止视频/直播客户端后台产生高并发 UDP 上传触发校园网限速或封号。'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'ntp_hijack', _('劫持局域网 UDP/123 NTP 同步到本机'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'block_quic', _('阻断 QUIC (UDP/443)'),
			_('默认关闭。开启可能影响手游内热更下载。'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'block_stun', _('阻断 WebRTC STUN (UDP 3478/5349/19302)'),
			_('默认关闭。防止网页 STUN 探测内网拓扑；玩 Steam 语音/P2P 游戏时建议保持关闭。'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'ipv6_guard', _('阻断 LAN IPv6 转发防多终端泄漏'));
		o.rmempty = false;

		o = s.taboption('proto', form.Flag, 'dns_filter_aaaa', _('过滤 AAAA (IPv6) DNS 解析'));
		o.rmempty = false;
		o.depends('ipv6_guard', '1');

		o = s.taboption('proto', form.Flag, 'ipv6_nat66', _('教育网原生 IPv6 单终端 NAT66 伪装'),
			_('关闭 IPv6 阻断后可选开启：全宿舍共享路由器单终端 IPv6 出口，自动统一 Hop Limit 与 DSCP。'));
		o.rmempty = false;
		o.depends('ipv6_guard', '0');

		o = s.taboption('proto', form.Flag, 'dpi_split', _('启用智能游戏与业务域名分流 (nftset)'),
			_('无畏契约（国服/国际服/ACE/Vivox）、Steam/Deadlock、暴雪、Epic、主机、米哈游等域名自动直通免排队，双终端模式按系统分流防串线。'));
		o.rmempty = false;

		o = s.taboption('proto', form.DynamicList, 'custom_game_domains', _('自定义游戏 / 下载免排队域名'));
		o.placeholder = 'down.example.com';
		o.depends('dpi_split', '1');

		o = s.taboption('proto', form.DynamicList, 'custom_drop_udp_domains', _('自定义高危 UDP 探测阻断域名'));
		o.placeholder = 'probe.example.com';
		o.depends('dpi_split', '1');

		/* Tab 5: DHCP 指纹 */
		o = s.taboption('dhcp', form.ListValue, 'dhcp_fingerprint', _('主 WAN DHCP 客户端指纹'));
		o.value('windows', _('Windows PC (MSFT 5.0 + Win Option 55)'));
		o.value('android', _('Android 手机 (android-dhcp-16 + Android Option 55)'));
		o.value('none', _('关闭伪装（系统默认）'));

		o = s.taboption('dhcp', form.Value, 'pc_hostname', _('Windows 主机名（Option 12）'));
		o.depends('dhcp_fingerprint', 'windows');

		o = s.taboption('dhcp', form.Value, 'mb_hostname', _('Android 主机名（Option 12）'));
		o.depends('dhcp_fingerprint', 'android');

		/* 二、双终端分流配置 */
		s = m.section(form.NamedSection, 'dual', 'dual', _('二、双终端智能分流配置（仅 dual_split 模式生效）'));
		s.tab('dual_topo', _('接口与拓扑'));
		s.tab('dual_cls', _('分类与容灾'));

		o = s.taboption('dual_topo', form.ListValue, 'topology', _('副 WAN 拓扑适配'));
		o.value('auto', _('自动识别（优先无线 STA/wwan → 独立双网卡 → ARM 单口 macvlan）'));
		o.value('wifi_sta', _('校园 Wi-Fi 无线中继 (wwan / trm_wwan，推荐有线+校园Wi-Fi)'));
		o.value('dual_nic', _('独立双网卡（双墙口 / PVE / ESXi / KVM 虚拟机）'));
		o.value('macvlan', _('单 WAN 口 macvlan 虚拟子口（单墙口 ARM 硬路由）'));

		o = s.taboption('dual_topo', form.Value, 'wan_pc_iface', _('PC 主出口逻辑接口'));
		o.default = 'wan';

		o = s.taboption('dual_topo', form.Value, 'wan_mb_iface', _('移动副出口逻辑接口'));
		o.default = 'wan_mb';

		o = s.taboption('dual_topo', form.Value, 'wan_mb_device', _('副出口物理/虚拟网卡名（留空自动探测）'));
		o = s.taboption('dual_topo', form.Value, 'wan_mb_mac', _('副出口固定 MAC（留空自动生成）'));

		o = s.taboption('dual_cls', form.ListValue, 'failover_policy', _('副 WAN 断线策略'));
		o.value('fallback', _('兜底走主口（自动按出口改写 PC UA，不断网不串指纹）'));
		o.value('strict', _('严格隔离（副口断线时手机不走主口）'));

		o = s.taboption('dual_cls', form.Flag, 'dhcp_classify', _('启用 LAN DHCP 指纹精准分类'),
			_('通过 dnsmasq Option 60 / Option 55 / 主机名精准识别 Windows / macOS / Linux PC 与手机。'));
		o.rmempty = false;

		o = s.taboption('dual_cls', form.Value, 'pc_ttl_threshold', _('TTL 兜底分类阈值（<= 此值归入移动通道）'));
		o.datatype = 'range(1,128)';
		o.default = '64';

		/* 三、网页保活（轻量折叠） */
		s = m.section(form.NamedSection, 'portal', 'portal', _('三、简易网页认证保活（如需完整校园网认证请使用“校园网认证中心”）'));
		o = s.option(form.Flag, 'enabled', _('启用简易保活'));
		o.rmempty = false;
		o = s.option(form.Value, 'check_url', _('连通性探测 URL'));
		o.default = 'http://connect.rom.miui.com/generate_204';
		o.depends('enabled', '1');
		o = s.option(form.Value, 'check_interval', _('检测间隔（秒）'));
		o.datatype = 'range(10,3600)';
		o.default = '60';
		o.depends('enabled', '1');
		o = s.option(form.Value, 'login_url', _('登录接口 URL'));
		o.depends('enabled', '1');
		o = s.option(form.ListValue, 'login_method', _('请求方法'));
		o.value('GET', 'GET');
		o.value('POST', 'POST');
		o.depends('enabled', '1');
		o = s.option(form.Value, 'login_data', _('POST 表单数据'));
		o.depends({ enabled: '1', login_method: 'POST' });
		o = s.option(form.Value, 'custom_script', _('自定义脚本路径（可选）'));
		o.depends('enabled', '1');

		return m.render();
	}
});
