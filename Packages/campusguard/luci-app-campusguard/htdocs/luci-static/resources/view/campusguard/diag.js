'use strict';
'require view';
'require rpc';
'require ui';

var callDiag = rpc.declare({ object: 'luci.campusguard', method: 'diag', expect: {} });
var callRepair = rpc.declare({ object: 'luci.campusguard', method: 'repair', params: [ 'action' ], expect: {} });
var callWizard = rpc.declare({
	object: 'luci.campusguard',
	method: 'apply_wizard',
	params: [ 'mode', 'auth', 'username', 'password', 'province', 'esurfing_profile' ],
	expect: {}
});

function statusTag(st) {
	var bg = '#607d8b', txt = st || 'unknown';
	if (st === 'pass') { bg = '#2e7d32'; txt = '正常'; }
	else if (st === 'warn') { bg = '#ef6c00'; txt = '提醒'; }
	else if (st === 'fail') { bg = '#c62828'; txt = '异常'; }
	return E('span', {
		'style': 'display:inline-block;padding:2px 8px;border-radius:4px;font-size:12px;color:#fff;background:' + bg
	}, txt);
}

return view.extend({
	load: function() {
		return callDiag().catch(function() { return { steps: [] }; });
	},

	render: function(diagData) {
		var modeSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'single_pc' }, '单终端伪装 - Windows PC（推荐默认）'),
			E('option', { 'value': 'single_mb' }, '单终端伪装 - Android 手机'),
			E('option', { 'value': 'dual_split' }, '双终端分流（PC→WAN1 / 手机→WAN2）')
		]);

		var authSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'none' }, '无需额外客户端（纯 DHCP / 网页手动认证）'),
			E('option', { 'value': 'mentohust' }, 'MentoHUST（锐捷 / 赛尔 802.1X）'),
			E('option', { 'value': 'minieap' }, 'MiniEAP（现代锐捷 V3/V4 802.1X）'),
			E('option', { 'value': 'drcom' }, 'Dr.COM (DogCom)'),
			E('option', { 'value': 'atclient' }, '安朗 / 安腾 (ATClient UDP 3848)'),
			E('option', { 'value': 'esurfing' }, '天翼校园 / 飞Young（湖北 / 云南）'),
			E('option', { 'value': 'weblogin' }, '开源网页自动登录 (WebLogin)'),
			E('option', { 'value': 'netkeeper' }, 'NetKeeper / 闪讯 PPPoE 多省拨号')
		]);

		var esSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'hubei_mac' }, '湖北飞Young Mac (!^Mswx0)'),
			E('option', { 'value': 'hubei_android' }, '湖北飞Young Android (!^Adcm0)'),
			E('option', { 'value': 'yunnan_web' }, '云南天翼 Web (!^B6EA)'),
			E('option', { 'value': 'yunnan_pppoe' }, '云南天翼 PPPoE (!^B6EA)'),
			E('option', { 'value': 'yunnan_dhcp_pppoe' }, '云南先切DHCP认证再切PPPoE')
		]);

		var nkSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'chongqing' }, '重庆 (cqxinliradius002)'),
			E('option', { 'value': 'hubei' }, '湖北 (hubtxinli01)'),
			E('option', { 'value': 'zhejiang_xiaoyuan' }, '浙江校园闪讯'),
			E('option', { 'value': 'shandong' }, '山东移动'),
			E('option', { 'value': 'hebei' }, '河北网通'),
			E('option', { 'value': 'shanxi' }, '山西翼讯'),
			E('option', { 'value': 'gansu' }, '甘肃电信'),
			E('option', { 'value': 'hainan' }, '海南')
		]);

		var userInp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': '校园网账号（可选）' });
		var passInp = E('input', { 'type': 'password', 'class': 'cbi-input-text', 'placeholder': '校园网密码（可选）' });

		var esRow = E('div', { 'class': 'cbi-value', 'style': 'display:none' }, [
			E('label', { 'class': 'cbi-value-title' }, _('天翼省区模板')),
			E('div', { 'class': 'cbi-value-field' }, [ esSel ])
		]);
		var nkRow = E('div', { 'class': 'cbi-value', 'style': 'display:none' }, [
			E('label', { 'class': 'cbi-value-title' }, _('NetKeeper 省区')),
			E('div', { 'class': 'cbi-value-field' }, [ nkSel ])
		]);

		authSel.addEventListener('change', function() {
			esRow.style.display = (authSel.value === 'esurfing') ? '' : 'none';
			nkRow.style.display = (authSel.value === 'netkeeper') ? '' : 'none';
		});

		var diagContainer = E('div', {});
		var renderDiagTable = function(d) {
			var steps = (d && d.steps) || [];
			var rows = [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, _('检查项')),
					E('th', { 'class': 'th' }, _('状态')),
					E('th', { 'class': 'th' }, _('详细信息'))
				])
			];
			steps.forEach(function(it) {
				rows.push(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td' }, it.name || it.id),
					E('td', { 'class': 'td' }, statusTag(it.status)),
					E('td', { 'class': 'td' }, it.detail || '')
				]));
			});
			diagContainer.innerHTML = '';
			diagContainer.appendChild(E('p', { 'style': 'font-size:12px;color:#666' }, _('检测时间：') + ((d && d.timestamp) || '-')));
			diagContainer.appendChild(E('table', { 'class': 'table' }, rows));
		};
		renderDiagTable(diagData);

		var runRepair = function(action, label) {
			return callRepair(action).then(function(r) {
				ui.addNotification(null, E('p', r.ok ? (label + ' 已触发执行。') : (label + ' 执行失败。')), r.ok ? 'info' : 'error');
				setTimeout(function() {
					callDiag().then(renderDiagTable);
				}, 1500);
			});
		};

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('一键综合诊断与快速向导')),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('一、新手三步快速配置向导')),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('1. 选择防检测模式')),
					E('div', { 'class': 'cbi-value-field' }, [ modeSel ])
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('2. 选择校园网认证方式')),
					E('div', { 'class': 'cbi-value-field' }, [ authSel ])
				]),
				esRow,
				nkRow,
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('3. 认证账号 / 密码')),
					E('div', { 'class': 'cbi-value-field' }, [ userInp, E('span', { 'style': 'margin:0 6px' }, ''), passInp ])
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, ''),
					E('div', { 'class': 'cbi-value-field' }, [
						E('button', {
							'class': 'cbi-button cbi-button-apply',
							'click': function() {
								callWizard(modeSel.value, authSel.value, userInp.value, passInp.value, nkSel.value, esSel.value).then(function(res) {
									ui.addNotification(null, E('p', res.ok ? _('向导配置已一键应用并重载服务！') : _('向导应用失败。')), res.ok ? 'info' : 'error');
									setTimeout(function() { callDiag().then(renderDiagTable); }, 1500);
								});
							}
						}, _('一键应用向导配置'))
					])
				])
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('二、全链路综合诊断与一键修复')),
				E('div', { 'style': 'margin-bottom:10px;display:flex;flex-wrap:wrap;gap:8px' }, [
					E('button', { 'class': 'cbi-button cbi-button-apply', 'click': function() { callDiag().then(renderDiagTable); } }, _('立即重新诊断')),
					E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { runRepair('renew_wan', '重获 WAN IP'); } }, _('重获 WAN IP')),
					E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { runRepair('restart_campusguard', '重启防检测核心'); } }, _('重启防检测核心')),
					E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { runRepair('restart_campusauth', '重启校园认证'); } }, _('重启校园认证')),
					E('button', { 'class': 'cbi-button cbi-button-negative', 'click': function() { runRepair('auto_ifdown', '一键断网下线'); } }, _('一键断网下线')),
					E('button', { 'class': 'cbi-button cbi-button-positive', 'click': function() { runRepair('auto_ifup', '一键上线重拨'); } }, _('一键上线重拨'))
				]),
				diagContainer
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
