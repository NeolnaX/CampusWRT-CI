'use strict';
'require view';
'require rpc';
'require ui';

var callReadFile = rpc.declare({ object: 'luci.campusauth', method: 'read_file', params: [ 'target' ], expect: {} });
var callWriteFile = rpc.declare({ object: 'luci.campusauth', method: 'write_file', params: [ 'target', 'content' ], expect: {} });
var callLog = rpc.declare({ object: 'luci.campusauth', method: 'log', params: [ 'name' ], expect: {} });

return view.extend({
	load: function() {
		return Promise.all([
			callReadFile('dogcom').catch(function() { return {}; }),
			callReadFile('weblogin').catch(function() { return {}; }),
			callLog('weblogin').catch(function() { return {}; })
		]);
	},

	render: function(data) {
		var dogText = E('textarea', { 'style': 'width:100%;height:180px;font-family:monospace' }, (data[0] && data[0].content) || '');
		var wlText = E('textarea', { 'style': 'width:100%;height:180px;font-family:monospace' }, (data[1] && data[1].content) || '');
		var logPre = E('pre', { 'style': 'background:#111;color:#d6f5d6;padding:12px;border-radius:6px;max-height:320px;overflow:auto' }, (data[2] && data[2].log) || '(empty)');

		var logSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'weblogin' }, 'WebLogin 主口日志'),
			E('option', { 'value': 'weblogin2' }, 'WebLogin 副口 (Wi-Fi/WAN2) 日志'),
			E('option', { 'value': 'esurfing' }, '天翼/飞Young 日志'),
			E('option', { 'value': 'mentohust1' }, 'MentoHUST 主认证日志'),
			E('option', { 'value': 'mentohust2' }, 'MentoHUST 二级级联日志'),
			E('option', { 'value': 'minieap' }, 'MiniEAP 日志'),
			E('option', { 'value': 'drcom' }, 'Dr.COM (DogCom) 日志'),
			E('option', { 'value': 'atclient' }, 'ATClient 安朗日志'),
			E('option', { 'value': 'portalrelay' }, 'PortalRelay 日志'),
			E('option', { 'value': 'watchdog' }, '看门狗 / 定时断网重连日志'),
			E('option', { 'value': 'pppoe' }, 'PPPoE Server 日志')
		]);

		var refreshLog = function() {
			callLog(logSel.value).then(function(res) {
				logPre.textContent = (res && res.log) || '(empty)';
			});
		};
		logSel.addEventListener('change', refreshLog);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('认证脚本在线编辑与实时日志')),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Dr.COM 配置文件 (/etc/campusauth/dogcom.conf)')),
				dogText,
				E('div', { 'style': 'margin-top:8px' }, [
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							callWriteFile('dogcom', dogText.value).then(function(r) {
								ui.addNotification(null, E('p', r.ok ? _('dogcom.conf 已保存。') : _('保存失败')), r.ok ? 'info' : 'error');
							});
						}
					}, _('保存 dogcom.conf'))
				])
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('自定义网页登录脚本 (/etc/campusauth/weblogin-custom.sh)')),
				wlText,
				E('div', { 'style': 'margin-top:8px' }, [
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							callWriteFile('weblogin', wlText.value).then(function(r) {
								ui.addNotification(null, E('p', r.ok ? _('weblogin-custom.sh 已保存并赋予执行权限。') : _('保存失败')), r.ok ? 'info' : 'error');
							});
						}
					}, _('保存 weblogin-custom.sh'))
				])
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('实时认证日志 (/tmp/campusauth/)')),
				E('div', { 'style': 'margin-bottom:8px;display:flex;gap:8px;align-items:center' }, [
					logSel,
					E('button', { 'class': 'cbi-button cbi-button-action', 'click': refreshLog }, _('刷新日志'))
				]),
				logPre
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
