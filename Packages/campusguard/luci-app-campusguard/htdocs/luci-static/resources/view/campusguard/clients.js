'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require ui';

var callClients = rpc.declare({
	object: 'luci.campusguard',
	method: 'clients',
	expect: { clients: [] }
});

var callReload = rpc.declare({
	object: 'luci.campusguard',
	method: 'reload',
	expect: {}
});

function clsBadge(cls) {
	var color = '#607d8b', text = '自动/未知';
	if (cls === 'pc') { color = '#1565c0'; text = 'PC (WAN1)'; }
	else if (cls === 'mobile') { color = '#2e7d32'; text = 'Mobile (WAN2)'; }
	return E('span', {
		'style': 'display:inline-block;padding:2px 8px;border-radius:4px;font-size:12px;color:#fff;background:' + color
	}, text);
}

return view.extend({
	load: function() {
		return Promise.all([
			callClients().catch(function() { return []; }),
			uci.load('campusguard')
		]);
	},

	render: function(data) {
		var clients = data[0] || [];
		var m, s, o;

		var quickAssign = function(c, routeVal, banVal) {
			var found = null;
			uci.sections('campusguard', 'client', function(sec) {
				if ((c.ip && sec.ip === c.ip) || (c.mac && sec.mac && sec.mac.toLowerCase() === c.mac.toLowerCase())) {
					found = sec['.name'];
				}
			});
			var sid = found || uci.add('campusguard', 'client');
			uci.set('campusguard', sid, 'enabled', '1');
			if (c.hostname) uci.set('campusguard', sid, 'comment', c.hostname);
			if (c.ip) uci.set('campusguard', sid, 'ip', c.ip);
			if (c.mac) uci.set('campusguard', sid, 'mac', c.mac);
			if (routeVal !== null) uci.set('campusguard', sid, 'route', routeVal);
			if (banVal !== null) uci.set('campusguard', sid, 'ban', banVal ? '1' : '0');
			return uci.save().then(function() {
				return uci.apply();
			}).then(function() {
				ui.addNotification(null, E('p', _('已更新终端 %s 策略并重载 nftables。').format(c.ip || c.mac)), 'info');
				window.location.reload();
			});
		};

		m = new form.Map('campusguard', _('终端分类与精细管控'),
			_('展示 dnsmasq Option 60 / 主机名自动识别的局域网终端（自动区分 Windows / macOS / Linux PC 与 Android / iOS 手机），并支持按设备强制指定出口、一键禁网拉黑及独立 KB/s 限速（更细颗粒度 HTB 限速也可使用“服务 -> EQoS”，静态 ARP 绑定见“网络 -> IP/MAC 绑定”）。'));

		s = m.section(form.NamedSection, 'dual', 'dual', _('在线终端自动识别列表'));
		s.anonymous = true;
		s.render = function() {
			var rows = [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, _('IP 地址')),
					E('th', { 'class': 'th' }, _('MAC 地址')),
					E('th', { 'class': 'th' }, _('主机名')),
					E('th', { 'class': 'th' }, _('DHCP Vendor (Opt 60)')),
					E('th', { 'class': 'th' }, _('自动分类')),
					E('th', { 'class': 'th' }, _('快捷管控'))
				])
			];
			if (!clients.length) {
				rows.push(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'colspan': '6' }, _('当前暂无在线局域网终端记录。'))
				]));
			} else {
				clients.forEach(function(c) {
					rows.push(E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, c.ip || '-'),
						E('td', { 'class': 'td' }, c.mac || '-'),
						E('td', { 'class': 'td' }, c.hostname || '-'),
						E('td', { 'class': 'td' }, c.vendor || '-'),
						E('td', { 'class': 'td' }, clsBadge(c.detected)),
						E('td', { 'class': 'td' }, [
							E('button', { 'class': 'cbi-button cbi-button-action', 'style': 'margin-right:4px', 'click': function() { quickAssign(c, 'pc', null); } }, _('走PC口')),
							E('button', { 'class': 'cbi-button cbi-button-action', 'style': 'margin-right:4px', 'click': function() { quickAssign(c, 'mobile', null); } }, _('走手机口')),
							E('button', { 'class': 'cbi-button cbi-button-reset', 'style': 'margin-right:4px', 'click': function() { quickAssign(c, 'auto', false); } }, _('恢复自动/解禁')),
							E('button', { 'class': 'cbi-button cbi-button-negative', 'click': function() { quickAssign(c, null, true); } }, _('一键禁网'))
						])
					]));
				});
			}
			return E('div', { 'class': 'cbi-section' }, [
				E('table', { 'class': 'table' }, rows)
			]);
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

		o = s.option(form.Value, 'dl_kbps', _('下行限速 (KB/s)'));
		o.datatype = 'uinteger';
		o.default = '0';

		o = s.option(form.Value, 'ul_kbps', _('上行限速 (KB/s)'));
		o.datatype = 'uinteger';
		o.default = '0';

		return m.render();
	}
});
