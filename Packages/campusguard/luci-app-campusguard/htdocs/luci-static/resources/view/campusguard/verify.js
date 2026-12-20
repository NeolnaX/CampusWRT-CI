'use strict';
'require view';
'require rpc';
'require ui';
'require campusguard.ui as cgui';

var callStatus = rpc.declare({
	object: 'luci.campusguard',
	method: 'status',
	expect: {}
});

var callCapture = rpc.declare({
	object: 'luci.campusguard',
	method: 'capture',
	params: [ 'seconds' ],
	expect: {}
});

var callReload = rpc.declare({
	object: 'luci.campusguard',
	method: 'reload',
	expect: {}
});

function kvCard(title, badgeEl, rows) {
	return E('div', { 'class': 'cw-card' }, [
		E('div', { 'class': 'cw-card-hd' }, [
			E('h3', { 'class': 'cw-card-title' }, title),
			badgeEl || ''
		]),
		E('table', { 'class': 'cw-kv' }, rows.map(function(r) {
			return E('tr', {}, [
				E('td', {}, r[0]),
				E('td', { 'class': typeof r[1] === 'string' ? 'cw-mono' : '' }, r[1])
			]);
		}))
	]);
}

return view.extend({
	load: function() {
		return callStatus().catch(function() { return {}; });
	},

	_buildFlowBadge: function(st) {
		var fm = st.flow_offload_mode || 'strict';
		var ft = st.cg_flowtable_state || 0;
		var fw4Off = (st.flow_offloading_sw == 0 && st.flow_offloading_hw == 0);
		if (fm === 'selective_hw' || fm === 'selective_sw') {
			var label = ft == 2 ? '选择性 PPE 硬件卸载' : (ft == 1 ? '选择性软件流表' : '等待 WAN 就绪');
			return cgui.pill(fw4Off ? 'ok' : 'err', fw4Off ? label : '警告：全局 fw4 卸载未关闭');
		}
		if (fm === 'passthrough')
			return cgui.pill('info', '不干预 (fw4=' + (st.flow_offloading_sw || 0) + '/' + (st.flow_offloading_hw || 0) + ')');
		return cgui.pill(fw4Off ? 'ok' : 'err', fw4Off ? '严格关闭 (安全)' : '全局卸载开启 (有风险)');
	},

	_renderBody: function(st) {
		st = st || {};
		var allOk = (st.enabled == 1 && st.uarf_running == 1 && st.nft_campusguard == 1);
		var hasCap = !!(st.capture && st.capture !== 'skipped');
		var capText = hasCap
			? st.capture
			: '尚未执行抓包抽样 — 点击右上角“WAN 侧 5 秒抓包验真”按钮，直接采样 5 秒真实出站报文并核验 TTL / IPID。';

		return E('div', {}, [
			E('div', { 'class': 'cw-grid-2' }, [
				kvCard(_('1. 核心引擎与内核基线'),
					cgui.pill(allOk ? 'ok' : 'warn', allOk ? '运行正常' : '需检查'), [
						[_('平台与内核'), '%s · Linux %s'.format(st.arch || '-', st.kernel || '-')],
						[_('CampusGuard 状态'), cgui.pill(st.enabled == 1 ? 'ok' : 'err', st.enabled == 1 ? ('已启用 · ' + (st.mode || '-')) : '已停用')],
						[_('UARF 核心引擎'), cgui.pill(st.uarf_running == 1 ? 'ok' : 'err', st.uarf_running == 1 ? ('运行中 · NFQ=' + (st.nfq_bound || 0)) : '未运行')],
						[_('eBPF JIT / TCX 钩子'), cgui.pill(st.ebpf_tc_active == 1 ? 'ok' : 'warn', (st.ebpf_jit == 1 ? 'JIT开' : 'JIT关') + ' · ' + (st.ebpf_tc_active == 1 ? 'TCX 已挂载' : '未挂载'))],
						[_('nftables 规则表'), cgui.pill(st.nft_campusguard == 1 ? 'ok' : 'err', 'table=' + (st.nft_campusguard ? 'OK' : 'NO') + ' · uarf=' + (st.nft_uarf ? 'OK' : 'NO'))],
						[_('Flow Offloading / PPE'), this._buildFlowBadge(st)],
						[_('多核网络分流 (RPS/RFS)'), cgui.pill(st.packet_steering >= 1 ? 'ok' : 'muted', st.packet_steering == 2 ? '全核均衡 (mode=2)' : (st.packet_steering == 1 ? '已开启 (mode=1)' : '未开启'))]
					]),
				kvCard(_('2. 协议栈与 DHCP 指纹'),
					cgui.pill('info', st.dhcp_vendorid || '默认指纹', false), [
						[_('防火墙安全基线'), 'FORWARD=%s · SYN_FLOOD=%s'.format(st.firewall_forward || '-', st.firewall_syn_flood)],
						[_('TCP Timestamps / ECN'), 'ts=%s · ecn=%s · syn_retries=%s'.format(st.sysctl_tcp_timestamps, st.sysctl_tcp_ecn, st.sysctl_syn_retries)],
						[_('本地端口范围 / 拥塞'), '%s · %s'.format(st.sysctl_port_range || '-', st.sysctl_cc || '-')],
						[_('DHCP VendorID (Opt 60)'), st.dhcp_vendorid || '-'],
						[_('DHCP Hostname (Opt 12)'), st.dhcp_hostname || '-'],
						[_('DHCP Option 55'), st.dhcp_reqopts || '-']
					]),
				kvCard(_('3. DNS / 协议防泄漏与分流'),
					cgui.pill(st.dpi_split ? 'ok' : 'muted', st.dpi_split ? '业务分流已开启' : '未开启', false), [
						[_('内置 DoH 加密引擎'), st.dns_upstream_mode === 'campus_dhcp'
							? cgui.pill('info', '校内 DHCP 直连模式', false)
							: cgui.pill(st.doh_running == 1 ? 'ok' : 'err', st.doh_running == 1 ? ('运行中 · ' + (st.doh_endpoints || 'DoH')) : 'DoH 未运行')],
						[_('埋点 / PCDN / HTTP-DNS'), '埋点=%s · PCDN=%s · HTTP-DNS=%s'.format(st.dns_blocklist ? 'ON' : 'OFF', st.block_pcdn ? 'ON' : 'OFF', st.dns_block_httpdns_mode || (st.dns_block_httpdns ? 'smart' : 'off'))],
						[_('AAAA / NTP / 低TTL Ping'), 'AAAA=%s · NTP=%s · Ping=%s'.format(st.dns_filter_aaaa ? 'ON' : 'OFF', st.ntp_server ? 'ON' : 'OFF', st.icmp_drop_low_ttl ? 'ON' : 'OFF')],
						[_('IPv6 防护策略'), st.ipv6_guard ? '严格阻断 LAN IPv6' : (st.ipv6_nat66 ? '教育网 IPv6 NAT66 单终端伪装' : '放行 IPv6 + HopLimit 归一')],
						[_('游戏 / 直播 CDN 白名单'), '游戏 ' + (st.dpi_game_ips || 0) + ' IP · 直播护航 ' + (st.dpi_live_ips || 0) + ' IP'],
						[_('PC / 手机 / 高危 UDP'), 'PC=' + (st.dpi_pc_ips || 0) + ' · MB=' + (st.dpi_mb_ips || 0) + ' · DROP=' + (st.dpi_drop_ips || 0)]
					]),
				kvCard(_('4. WAN 出口与双线路由表'),
					cgui.pill(st.wan_pc_ip && st.wan_pc_ip !== 'none' ? 'ok' : 'warn', st.wan_pc_ip || '无 WAN IP'), [
						[_('PC 主出口网卡'), st.wan_pc_dev || '-'],
						[_('PC 主出口 IP'), st.wan_pc_ip || '-'],
						[_('PC 策略表 (table 1000)'), cgui.pill(st.table_1000_default ? 'ok' : 'muted', st.table_1000_default ? '已就绪' : '单线无需')],
						[_('移动副出口网卡'), st.wan_mb_dev || 'none'],
						[_('移动副出口 IP'), st.wan_mb_ip || 'none'],
						[_('移动策略表 (table 1001)'), cgui.pill(st.table_1001_default ? 'ok' : 'muted', st.table_1001_default ? '已就绪' : '未启用')]
					])
			]),
			E('div', { 'class': 'cw-card' }, [
				E('div', { 'class': 'cw-card-hd' }, [
					E('h3', { 'class': 'cw-card-title' }, _('WAN 侧真实出站抓包验真结果')),
					cgui.pill(hasCap ? 'ok' : 'muted', hasCap ? '已采样' : '待执行', false)
				]),
				E('pre', { 'class': 'cw-term' }, capText)
			])
		]);
	},

	render: function(st) {
		cgui.injectCss();
		var self = this;
		var bodyHost = E('div', {}, [self._renderBody(st)]);

		var btnRefresh = E('button', {
			'class': 'cbi-button cbi-button-action',
			'click': function() {
				callStatus().then(function(res) {
					bodyHost.innerHTML = '';
					bodyHost.appendChild(self._renderBody(res));
				});
			}
		}, _('刷新核验'));

		var btnCapture = E('button', {
			'class': 'cbi-button cbi-button-apply',
			'click': function() {
				ui.showModal(_('正在 WAN 侧抓包验真'), [
					E('p', { 'class': 'spinning' }, _('正在 WAN 口采样 5 秒真实出站数据包（核验 TTL / IPID），请稍候...'))
				]);
				callCapture(5).then(function(res) {
					ui.hideModal();
					bodyHost.innerHTML = '';
					bodyHost.appendChild(self._renderBody(res));
				}).catch(function(err) {
					ui.hideModal();
					ui.addNotification(null, E('p', String(err)), 'error');
				});
			}
		}, _('WAN 侧 5 秒抓包验真'));

		var btnReload = E('button', {
			'class': 'cbi-button cbi-button-reset',
			'click': function() {
				callReload().then(function() {
					return callStatus();
				}).then(function(res) {
					bodyHost.innerHTML = '';
					bodyHost.appendChild(self._renderBody(res));
					ui.addNotification(null, E('p', _('CampusGuard 防检测引擎已重新加载。')), 'info');
				});
			}
		}, _('重载引擎'));

		return E('div', { 'class': 'cw-page' }, [
			E('div', { 'class': 'cw-hero' }, [
				E('div', {}, [
					E('div', { 'class': 'cw-hero-title' }, _('状态核验与 WAN 出口抓包')),
					E('p', { 'class': 'cw-hero-desc' }, _('直接校验内核 eBPF TCX、nftables、UARF (ua2f-rs)、Flow Offloading 安全性与 WAN 口真实出站报文特征。'))
				]),
				E('div', { 'class': 'cw-hero-actions' }, [btnRefresh, btnCapture, btnReload])
			]),
			bodyHost
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
