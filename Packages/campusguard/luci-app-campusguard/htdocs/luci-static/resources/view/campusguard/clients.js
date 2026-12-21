'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require ui';
'require campusguard.ui as cgui';

var callClients = rpc.declare({
	object: 'luci.campusguard',
	method: 'clients',
	expect: { clients: [] }
});

var callQosSetClient = rpc.declare({
	object: 'luci.campusqos',
	method: 'set_client',
	params: ['ip', 'dl_kbps', 'ul_kbps', 'priority']
});

function clsPill(cls) {
	if (cls === 'pc') return cgui.pill('info', 'PC · WAN1');
	if (cls === 'mobile') return cgui.pill('purple', 'Mobile · WAN2');
	return cgui.pill('muted', '自动 / 未知');
}

return view.extend({
	load: function() {
		return Promise.all([
			callClients().catch(function() { return []; }),
			uci.load('campusguard')
		]);
	},

	render: function(data) {
		cgui.injectCss();
		var clients = data[0] || [];
		var m, s, o;

		var quickBusy = false;
		var quickAssign = function(c, routeVal, banVal, httpdnsVal) {
			if (quickBusy) return;
			quickBusy = true;
			var matched = [];
			uci.sections('campusguard', 'client', function(sec) {
				if ((c.ip && sec.ip === c.ip) || (c.mac && sec.mac && sec.mac.toLowerCase() === c.mac.toLowerCase()))
					matched.push(sec['.name']);
			});
			var sid = matched.length ? matched[0] : uci.add('campusguard', 'client');
			for (var di = 1; di < matched.length; di++)
				uci.remove('campusguard', matched[di]);
			uci.set('campusguard', sid, 'enabled', '1');
			if (c.hostname) uci.set('campusguard', sid, 'comment', c.hostname);
			if (c.ip) uci.set('campusguard', sid, 'ip', c.ip);
			if (c.mac) uci.set('campusguard', sid, 'mac', c.mac);
			if (routeVal !== null) uci.set('campusguard', sid, 'route', routeVal);
			if (banVal !== null) uci.set('campusguard', sid, 'ban', banVal ? '1' : '0');
			if (httpdnsVal !== null && httpdnsVal !== undefined) uci.set('campusguard', sid, 'httpdns_bypass', httpdnsVal ? '1' : '0');
			return uci.save().then(function() {
				return uci.apply();
			}).then(function() {
				ui.addNotification(null, E('p', _('已更新终端 %s 策略并重载 nftables。').format(c.ip || c.mac)), 'info');
				window.location.reload();
			}).catch(function(err) {
				quickBusy = false;
				ui.addNotification(null, E('p', _('保存终端规则失败: %s').format(err && err.message ? err.message : String(err))), 'error');
			});
		};

		var quickQosVip = function(c) {
			if (!c.ip) return;
			callQosSetClient(c.ip, 0, 0, 'gaming').then(function(r) {
				if (r && r.ok) {
					ui.addNotification(null, E('p', _('已将 %s (%s) 设为 CampusQoS 电竞 VIP（P0 免排队，5ms 热生效）。').format(c.hostname || c.ip, c.ip)), 'info');
				} else {
					ui.addNotification(null, E('p', _('同步 CampusQoS 失败，请确认已安装并启用 CampusQoS。')), 'warning');
				}
			}).catch(function() {
				ui.addNotification(null, E('p', _('未检测到 CampusQoS 插件服务。')), 'warning');
			});
		};

		var listHost = E('div', {});
		var renderList = function(list) {
			var pcCnt = 0, mbCnt = 0, ruleCnt = 0, banCnt = 0;
			list.forEach(function(c) {
				if (c.detected === 'pc') pcCnt++;
				else if (c.detected === 'mobile') mbCnt++;
			});
			uci.sections('campusguard', 'client', function(sec) {
				if (sec.enabled !== '0') {
					ruleCnt++;
					if (sec.ban === '1') banCnt++;
				}
			});

			var rows = [];
			if (!list.length) {
				rows.push(E('tr', {}, [
					E('td', { 'colspan': '5', 'class': 'cw-empty' }, _('当前暂无在线局域网终端记录。'))
				]));
			} else {
				list.forEach(function(c) {
					rows.push(E('tr', {}, [
						E('td', {}, [
							E('div', { 'style': 'font-weight:600;' }, c.hostname || _('未命名设备')),
							E('div', { 'class': 'cw-mono', 'style': 'opacity:.72;font-size:11.5px;' }, c.ip || '-')
						]),
						E('td', { 'class': 'cw-mono' }, c.mac || '-'),
						E('td', { 'class': 'cw-mono', 'style': 'opacity:.8;max-width:200px;word-break:break-all;' }, c.vendor || '-'),
						E('td', {}, clsPill(c.detected)),
						E('td', { 'style': 'text-align:right;' }, E('div', { 'class': 'cw-btn-group', 'style': 'justify-content:flex-end;' }, [
							E('button', { 'class': 'cbi-button cbi-button-apply cw-btn-xs', 'click': function() { quickQosVip(c); } }, _('QoS VIP')),
							E('button', { 'class': 'cbi-button cbi-button-action cw-btn-xs', 'click': function() { quickAssign(c, null, null, true); } }, _('放行DoH')),
							E('button', { 'class': 'cbi-button cbi-button-action cw-btn-xs', 'click': function() { quickAssign(c, 'pc', null, null); } }, _('PC口')),
							E('button', { 'class': 'cbi-button cbi-button-action cw-btn-xs', 'click': function() { quickAssign(c, 'mobile', null, null); } }, _('手机口')),
							E('button', { 'class': 'cbi-button cbi-button-reset cw-btn-xs', 'click': function() { quickAssign(c, 'auto', false, false); } }, _('自动/解禁')),
							E('button', { 'class': 'cbi-button cbi-button-negative cw-btn-xs', 'click': function() { quickAssign(c, null, true, null); } }, _('禁网'))
						]))
					]));
				});
			}

			listHost.innerHTML = '';
			listHost.appendChild(E('div', { 'class': 'cw-page' }, [
				E('div', { 'class': 'cw-hero' }, [
					E('div', {}, [
						E('div', { 'class': 'cw-hero-title' }, _('终端分类与精细管控')),
						E('p', { 'class': 'cw-hero-desc' }, _('基于 dnsmasq Option 60 / Option 55 / 主机名自动识别局域网 PC 与手机，支持按设备指定双线出口、一键禁网拉黑与独立限速。'))
					]),
					E('div', { 'class': 'cw-hero-actions' }, [
						E('button', {
							'class': 'cbi-button cbi-button-action',
							'click': function() {
								callClients().then(function(res) {
									renderList(res || []);
								});
							}
						}, _('刷新在线终端'))
					])
				]),
				E('div', { 'class': 'cw-grid' }, [
					cgui.kpi(_('在线终端总数'), String(list.length), _('局域网活跃 DHCP 租约'), 'ok'),
					cgui.kpi(_('已识别 PC 终端'), String(pcCnt), _('Windows / macOS / Linux'), 'info'),
					cgui.kpi(_('已识别移动终端'), String(mbCnt), _('Android / iOS 设备'), 'purple'),
					cgui.kpi(_('手动覆盖 / 禁网'), ruleCnt + ' / ' + banCnt, _('手动规则优先于自动分类'), banCnt > 0 ? 'err' : 'warn')
				]),
				E('div', { 'class': 'cw-card', 'style': 'margin-bottom:14px;' }, [
					E('div', { 'class': 'cw-card-hd' }, [
						E('h3', { 'class': 'cw-card-title' }, _('在线终端自动识别列表')),
						cgui.pill('info', list.length + ' 台在线', false)
					]),
					E('div', { 'style': 'overflow-x:auto;' }, [
						E('table', { 'class': 'cw-tbl' }, [
							E('thead', {}, E('tr', {}, [
								E('th', {}, _('终端 / IP')),
								E('th', {}, _('MAC 地址')),
								E('th', {}, _('DHCP Vendor (Opt 60)')),
								E('th', {}, _('自动分类')),
								E('th', { 'style': 'text-align:right;' }, _('快捷管控'))
							])),
							E('tbody', {}, rows)
						])
					])
				])
			]));
		};
		renderList(clients);

		m = new form.Map('campusguard');

		s = m.section(form.NamedSection, 'dual', 'dual');
		s.anonymous = true;
		s.render = function() {
			return listHost;
		};

		s = m.section(form.GridSection, 'client', _('手动终端规则（优先级高于自动识别）'));
		s.addremove = true;
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', _('启用'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'comment', _('备注'));
		o.placeholder = '如：舍友笔记本';

		o = s.option(form.Value, 'ip', _('IP 地址'));
		o.datatype = 'ip4addr';

		o = s.option(form.Value, 'mac', _('MAC 地址（禁网可选）'));
		o.datatype = 'macaddr';

		o = s.option(form.ListValue, 'route', _('双终端出口覆盖'));
		o.value('auto', _('自动识别'));
		o.value('pc', _('强制 PC 主口 (WAN1)'));
		o.value('mobile', _('强制移动副口 (WAN2)'));
		o.default = 'auto';

		o = s.option(form.Flag, 'ban', _('一键禁网'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.Flag, 'httpdns_bypass', _('免 HttpDNS 拦截'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.Value, 'dl_kbps', _('下行硬限速 (KB/s，1 MB/s = 1024；建议优先用 CampusQoS kbps)'));
		o.datatype = 'uinteger';
		o.default = '0';

		o = s.option(form.Value, 'ul_kbps', _('上行硬限速 (KB/s，1 MB/s = 1024；建议优先用 CampusQoS kbps)'));
		o.datatype = 'uinteger';
		o.default = '0';

		return m.render();
	}
});
