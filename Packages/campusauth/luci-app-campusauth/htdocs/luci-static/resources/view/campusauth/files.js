'use strict';
'require view';
'require rpc';
'require ui';
'require poll';
'require campusauth.ui as caui';

var callReadFile = rpc.declare({ object: 'luci.campusauth', method: 'read_file', params: [ 'target' ], expect: {} });
var callWriteFile = rpc.declare({ object: 'luci.campusauth', method: 'write_file', params: [ 'target', 'content' ], expect: {} });
var callLog = rpc.declare({ object: 'luci.campusauth', method: 'log', params: [ 'name' ], expect: {} });

return view.extend({
	_autoRefresh: false,

	load: function() {
		return Promise.all([
			callReadFile('dogcom').catch(function() { return {}; }),
			callReadFile('weblogin').catch(function() { return {}; }),
			callLog('weblogin').catch(function() { return {}; })
		]);
	},

	render: function(data) {
		caui.injectCss();
		var self = this;

		var dogText = E('textarea', { 'class': 'cw-code', 'spellcheck': 'false' }, (data[0] && data[0].content) || '');
		var wlText = E('textarea', { 'class': 'cw-code', 'spellcheck': 'false' }, (data[1] && data[1].content) || '');
		var logPre = E('pre', { 'class': 'cw-term' }, (data[2] && data[2].log) || '(当前日志文件为空)');
		var linePill = caui.pill('info', '日志就绪', false);

		var logSel = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'weblogin' }, 'WebLogin 主口日志'),
			E('option', { 'value': 'weblogin2' }, 'WebLogin 副口 (Wi-Fi/WAN2) 日志'),
			E('option', { 'value': 'esurfing' }, '天翼 / 飞Young (WISPr) 日志'),
			E('option', { 'value': 'esurfingclient' }, '广东天翼 (ESurfingClient) 日志'),
			E('option', { 'value': 'campusmwan' }, 'CampusMWAN 多拨负载均衡状态与日志'),
			E('option', { 'value': 'mentohust1' }, 'MentoHUST 主认证日志'),
			E('option', { 'value': 'mentohust2' }, 'MentoHUST 二级级联日志'),
			E('option', { 'value': 'minieap' }, 'MiniEAP 日志'),
			E('option', { 'value': 'drcom' }, 'Dr.COM (DogCom) 日志'),
			E('option', { 'value': 'atclient' }, 'ATClient 安朗日志'),
			E('option', { 'value': 'portalrelay' }, 'PortalRelay 日志'),
			E('option', { 'value': 'watchdog' }, '看门狗 / 定时断网重连日志'),
			E('option', { 'value': 'notify' }, '手机 Webhook 推送通知日志'),
			E('option', { 'value': 'pppoe' }, 'PPPoE Server 日志')
		]);

		var refreshLog = function() {
			return callLog(logSel.value).then(function(res) {
				var txt = (res && res.log) || '(当前日志文件为空)';
				logPre.textContent = txt;
				logPre.scrollTop = logPre.scrollHeight;
				var lines = txt ? txt.split('\n').length : 0;
				linePill.textContent = lines + ' 行';
			}).catch(function() {});
		};
		logSel.addEventListener('change', refreshLog);

		var autoBtn = E('button', {
			'class': 'cbi-button cbi-button-neutral',
			'click': function() {
				self._autoRefresh = !self._autoRefresh;
				autoBtn.textContent = self._autoRefresh ? '停止自动跟踪' : '开启 3s 自动跟踪';
				if (self._autoRefresh) refreshLog();
			}
		}, '开启 3s 自动跟踪');

		poll.add(function() {
			if (!self._autoRefresh || document.hidden) return Promise.resolve();
			return refreshLog();
		}, 3);

		var paneLog = E('div', { 'class': 'cw-card' }, [
			E('div', { 'class': 'cw-toolbar' }, [
				E('div', { 'class': 'cw-chips' }, [
					logSel,
					E('button', { 'class': 'cbi-button cbi-button-action', 'click': refreshLog }, _('刷新日志')),
					autoBtn
				]),
				linePill
			]),
			logPre
		]);

		var paneDog = E('div', { 'class': 'cw-card', 'style': 'display:none;' }, [
			E('div', { 'class': 'cw-card-hd' }, [
				E('h3', { 'class': 'cw-card-title' }, _('Dr.COM 配置文件 (/etc/campusauth/dogcom.conf)')),
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function() {
						callWriteFile('dogcom', dogText.value).then(function(r) {
							ui.addNotification(null, E('p', r.ok ? _('dogcom.conf 已保存。') : _('保存失败')), r.ok ? 'info' : 'error');
						});
					}
				}, _('保存 dogcom.conf'))
			]),
			dogText
		]);

		var paneWl = E('div', { 'class': 'cw-card', 'style': 'display:none;' }, [
			E('div', { 'class': 'cw-card-hd' }, [
				E('h3', { 'class': 'cw-card-title' }, _('自定义网页登录脚本 (/etc/campusauth/weblogin-custom.sh)')),
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function() {
						callWriteFile('weblogin', wlText.value).then(function(r) {
							ui.addNotification(null, E('p', r.ok ? _('weblogin-custom.sh 已保存并赋予执行权限。') : _('保存失败')), r.ok ? 'info' : 'error');
						});
					}
				}, _('保存 weblogin-custom.sh'))
			]),
			wlText
		]);

		var tabs = [
			{ id: 'log', label: '实时认证日志控制台', pane: paneLog },
			{ id: 'dog', label: 'Dr.COM 配置 (dogcom.conf)', pane: paneDog },
			{ id: 'wl',  label: 'WebLogin 自定义脚本', pane: paneWl }
		];
		var tBtns = {};
		var switchTab = function(tid) {
			tabs.forEach(function(t) {
				t.pane.style.display = (t.id === tid) ? '' : 'none';
				tBtns[t.id].className = 'cw-segbtn' + (t.id === tid ? ' active' : '');
			});
		};

		return E('div', { 'class': 'cw-page' }, [
			E('div', { 'class': 'cw-hero' }, [
				E('div', {}, [
					E('div', { 'class': 'cw-hero-title' }, _('实时认证日志与脚本工作区')),
					E('p', { 'class': 'cw-hero-desc' }, _('查看所有校园网拨号器 / 看门狗运行日志（64KB 内存轮转、零闪存磨损），并在线编辑自定义脚本与 Dr.COM 配置。'))
				])
			]),
			E('div', { 'class': 'cw-segbar' }, tabs.map(function(t, idx) {
				var b = E('button', {
					'type': 'button',
					'class': 'cw-segbtn' + (idx === 0 ? ' active' : ''),
					'click': function() { switchTab(t.id); }
				}, t.label);
				tBtns[t.id] = b;
				return b;
			})),
			paneLog,
			paneDog,
			paneWl
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
