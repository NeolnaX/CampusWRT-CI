'use strict';
'require view';
'require rpc';
'require ui';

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

function badge(ok, textOk, textFail) {
	return E('span', {
		'style': 'display:inline-block;padding:2px 8px;border-radius:4px;font-weight:600;color:#fff;background:' + (ok ? '#2e7d32' : '#c62828')
	}, ok ? textOk : textFail);
}

return view.extend({
	load: function() {
		return callStatus().catch(function() { return {}; });
	},

	renderTable: function(st) {
		var rows = [
			[ _('架构 / 内核'), '%s | Linux %s'.format(st.arch || '-', st.kernel || '-') ],
			[ _('CampusGuard 状态'), badge(st.enabled == 1, '已启用 (' + (st.mode || '-') + ')', '已停用') ],
			[ _('eBPF 内核 JIT'), badge(st.ebpf_jit == 1, '已开启', '未开启') ],
			[ _('Aya eBPF TCX 钩子'), badge(st.ebpf_tc_active == 1, '已挂载', '未检测到') ],
			[ _('UARF 核心 (ua2f-rs)'), badge(st.uarf_running == 1, '运行中 (NFQ=' + (st.nfq_bound || 0) + ')', '未运行') ],
			[ _('nftables 调度'), 'campusguard=%s | uarf_nfq=%s'.format(st.nft_campusguard ? 'OK' : 'NO', st.nft_uarf ? 'OK' : 'NO') ],
			[ _('Flow Offloading / PPE 状态'), (function() {
				var fm = st.flow_offload_mode || 'strict';
				var ft = st.cg_flowtable_state || 0;
				var fw4Off = (st.flow_offloading_sw == 0 && st.flow_offloading_hw == 0);
				if (fm === 'selective_hw' || fm === 'selective_sw') {
					var label = ft == 2 ? '选择性 PPE 硬件卸载中 (MTK/QCA)' : (ft == 1 ? '选择性软件卸载中' : '等待 WAN 就绪');
					return badge(fw4Off, label, '警告：全局 fw4 卸载未关闭！');
				}
				if (fm === 'passthrough') {
					return badge(true, '不干预模式 (fw4=' + (st.flow_offloading_sw || 0) + '/' + (st.flow_offloading_hw || 0) + ')', '');
				}
				return badge(fw4Off, '严格关闭（安全）', '开启中（可能绕过防检测！）');
			})() ],
			[ _('防火墙基线'), 'FORWARD=%s | SYN_FLOOD=%s'.format(st.firewall_forward || '-', st.firewall_syn_flood) ],
			[ _('TCP 协议栈指纹'), 'timestamps=%s | ecn=%s | syn_retries=%s | ports=%s | cc=%s'.format(
				st.sysctl_tcp_timestamps, st.sysctl_tcp_ecn, st.sysctl_syn_retries, st.sysctl_port_range || '-', st.sysctl_cc || '-') ],
			[ _('DHCP 指纹'), 'VendorID="%s" | Hostname="%s" | Opt55="%s"'.format(
				st.dhcp_vendorid || '-', st.dhcp_hostname || '-', st.dhcp_reqopts || '-') ],
			[ _('DNS / NTP / 协议防护'), '埋点=%s | PCDN屏蔽=%s | STUN阻断=%s | AAAA过滤=%s | 本机NTP=%s | 低TTL Ping阻断=%s'.format(
				st.dns_blocklist ? 'ON' : 'OFF', st.block_pcdn ? 'ON' : 'OFF', st.block_stun ? 'ON' : 'OFF',
				st.dns_filter_aaaa ? 'ON' : 'OFF', st.ntp_server ? 'ON' : 'OFF', st.icmp_drop_low_ttl ? 'ON' : 'OFF') ],
			[ _('IPv6 策略'), st.ipv6_guard ? '严格阻断 LAN IPv6' : (st.ipv6_nat66 ? '教育网 IPv6 NAT66 单终端伪装 + HopLimit 归一化' : '放行 IPv6 + HopLimit/DSCP 归一化') ],
			[ _('智能业务分流 (nftset)'), '状态=%s | 游戏直通=%s IP | PC归口=%s | 手机归口=%s | 探测阻断=%s'.format(
				st.dpi_split ? 'ON' : 'OFF', st.dpi_game_ips || 0, st.dpi_pc_ips || 0, st.dpi_mb_ips || 0, st.dpi_drop_ips || 0) ],
			[ _('双终端策略路由'), 'WAN1(%s/%s) table1000=%s | WAN2(%s/%s) table1001=%s'.format(
				st.wan_pc_dev || '-', st.wan_pc_ip || '-', st.table_1000_default ? 'OK' : 'NONE',
				st.wan_mb_dev || '-', st.wan_mb_ip || '-', st.table_1001_default ? 'OK' : 'NONE') ],
			[ _('WAN 实时抓包抽样'), st.capture || '未执行' ]
		];

		return E('div', { 'class': 'table', 'id': 'cg-verify-table' }, rows.map(function(r) {
			return E('div', { 'class': 'tr' }, [
				E('div', { 'class': 'td left', 'style': 'width:240px;font-weight:600' }, r[0]),
				E('div', { 'class': 'td left' }, r[1])
			]);
		}));
	},

	render: function(st) {
		var self = this;
		var container = E('div', { 'class': 'cbi-section' }, [
			self.renderTable(st)
		]);

		var btnRefresh = E('button', {
			'class': 'cbi-button cbi-button-action',
			'click': function() {
				callStatus().then(function(res) {
					container.innerHTML = '';
					container.appendChild(self.renderTable(res));
				});
			}
		}, _('刷新状态'));

		var btnCapture = E('button', {
			'class': 'cbi-button cbi-button-apply',
			'style': 'margin-left:8px',
			'click': function() {
				ui.showModal(_('正在抓包验真'), [
					E('p', { 'class': 'spinning' }, _('正在 WAN 口采样 5 秒出站数据包，请稍候...'))
				]);
				callCapture(5).then(function(res) {
					ui.hideModal();
					container.innerHTML = '';
					container.appendChild(self.renderTable(res));
				}).catch(function(err) {
					ui.hideModal();
					ui.addNotification(null, E('p', String(err)), 'error');
				});
			}
		}, _('WAN 侧 5 秒抓包验真'));

		var btnReload = E('button', {
			'class': 'cbi-button cbi-button-reset',
			'style': 'margin-left:8px',
			'click': function() {
				callReload().then(function() {
					return callStatus();
				}).then(function(res) {
					container.innerHTML = '';
					container.appendChild(self.renderTable(res));
					ui.addNotification(null, E('p', _('CampusGuard 已重新加载。')), 'info');
				});
			}
		}, _('重载防检测引擎'));

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('CampusGuard 实时状态与出口验真')),
			E('div', { 'class': 'cbi-map-descr' }, _('直接核验 eBPF TCX、nftables、UARF (ua2f-rs)、Flow Offloading 与 WAN 出口真实出站 TTL / IPID。')),
			E('div', { 'style': 'margin-bottom:12px' }, [ btnRefresh, btnCapture, btnReload ]),
			container
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
