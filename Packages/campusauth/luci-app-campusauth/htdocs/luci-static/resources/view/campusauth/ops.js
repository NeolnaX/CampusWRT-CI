'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require campusauth.ui as caui';

var callApplySched = rpc.declare({ object: 'luci.campusauth', method: 'apply_schedules', expect: {} });
var callAutoDown = rpc.declare({ object: 'luci.campusauth', method: 'auto_ifdown', expect: {} });
var callAutoUp = rpc.declare({ object: 'luci.campusauth', method: 'auto_ifup', expect: {} });
var callTestNotify = rpc.declare({ object: 'luci.campusauth', method: 'test_notify', expect: {} });

var OPS_TABS = [
	{ id: 'watchdog', label: '断网自愈看门狗' },
	{ id: 'notify',   label: '手机推送通知' },
	{ id: 'schedule', label: '定时断网 / 上线计划' },
	{ id: 'pppoe',    label: 'PPPoE 服务端与中继' }
];

return view.extend({
	render: function() {
		caui.injectCss();
		var m, s, o;
		var activeTab = 'watchdog';
		var tabBtns = {};
		var tabNodes = {};

		var selectTab = function(tid) {
			activeTab = tid;
			OPS_TABS.forEach(function(t) {
				if (tabBtns[t.id])
					tabBtns[t.id].className = 'cw-segbtn' + (t.id === tid ? ' active' : '');
				var nodes = tabNodes[t.id] || [];
				for (var j = 0; j < nodes.length; j++)
					nodes[j].style.display = (t.id === tid) ? '' : 'none';
			});
		};

		var bindTabSection = function(tid, sec) {
			var origRender = sec.render.bind(sec);
			sec.render = function() {
				return Promise.resolve(origRender.apply(this, arguments)).then(function(el) {
					if (!tabNodes[tid]) tabNodes[tid] = [];
					tabNodes[tid].push(el);
					if (el && el.style)
						el.style.display = (tid === activeTab) ? '' : 'none';
					return el;
				});
			};
		};

		var headerNode = E('div', { 'class': 'cw-page' }, [
			E('div', { 'class': 'cw-hero' }, [
				E('div', {}, [
					E('div', { 'class': 'cw-hero-title' }, _('运维自动化：看门狗 / 推送通知 / 定时计划 / PPPoE')),
					E('p', { 'class': 'cw-hero-desc' }, _('统一管理全协议外网断线自愈看门狗、断网/认证异常手机 Webhook 推送、夜间定时断网重拨计划以及局域网 PPPoE 工具。'))
				]),
				E('div', { 'class': 'cw-hero-actions' }, [
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							callApplySched().then(function() {
								ui.addNotification(null, E('p', _('定时任务已同步写入 /etc/crontabs/root 并重载 cron。')), 'info');
							});
						}
					}, _('同步定时任务到 Cron')),
					E('button', {
						'class': 'cbi-button cbi-button-positive',
						'click': function() {
							callAutoUp().then(function() {
								ui.addNotification(null, E('p', _('已触发立即上线重拨与重认证。')), 'info');
							});
						}
					}, _('立即上线重拨')),
					E('button', {
						'class': 'cbi-button cbi-button-negative',
						'click': function() {
							callAutoDown().then(function() {
								ui.addNotification(null, E('p', _('已触发立即下线断网。')), 'warning');
							});
						}
					}, _('立即下线断网'))
				])
			]),
			E('div', { 'class': 'cw-segbar' }, OPS_TABS.map(function(t) {
				var btn = E('button', {
					'type': 'button',
					'class': 'cw-segbtn' + (t.id === activeTab ? ' active' : ''),
					'click': function() { selectTab(t.id); }
				}, t.label);
				tabBtns[t.id] = btn;
				return btn;
			}))
		]);

		m = new form.Map('campusauth');

		s = m.section(form.NamedSection, 'watchdog', '_hdr');
		s.anonymous = true;
		s.render = function() { return headerNode; };

		/* 1. Watchdog */
		s = m.section(form.NamedSection, 'watchdog', 'watchdog', _('全协议外网断线看门狗 (Watchdog)'));
		bindTabSection('watchdog', s);
		o = s.option(form.Flag, 'enabled', _('启用断网看门狗')); o.rmempty = false;
		o = s.option(form.Value, 'targets', _('Ping 探测目标（空格分隔）')); o.default = '223.5.5.5 119.29.29.29';
		o = s.option(form.Value, 'check_url', _('HTTP 探测 URL（推荐 204 接口，可穿透 302 劫持）'));
		o.placeholder = 'http://connect.rom.miui.com/generate_204';
		o = s.option(form.Value, 'interval', _('检测间隔（秒）')); o.datatype = 'range(10,3600)'; o.default = '30';
		o = s.option(form.Value, 'max_fail', _('连续失败触发次数')); o.datatype = 'range(1,20)'; o.default = '3';
		o = s.option(form.ListValue, 'action', _('断网自愈动作'));
		o.value('reauth', _('仅重启 CampusAuth 认证客户端'));
		o.value('ifup_reauth', _('重连 WAN 接口并重启 CampusAuth（推荐）'));
		o.value('reboot', _('重启路由器（自带 10 分钟防重启循环保护）'));

		/* 1.5 Webhook Push Notifications */
		s = m.section(form.NamedSection, 'notify', 'notify', _('断网 / 认证异常手机推送通知（零依赖纯 curl Webhook）'));
		bindTabSection('notify', s);
		o = s.option(form.Flag, 'enabled', _('启用手机推送通知')); o.rmempty = false;
		o = s.option(form.ListValue, 'channel', _('推送通道'));
		o.value('serverchan', _('Server酱 Turbo（微信推送）'));
		o.value('pushplus', _('PushPlus（微信/企微推送）'));
		o.value('feishu', _('飞书群机器人 Webhook'));
		o.value('dingtalk', _('钉钉群机器人 Webhook'));
		o.value('telegram', _('Telegram Bot'));
		o.value('custom', _('自定义 JSON Webhook'));
		o.default = 'serverchan';
		o = s.option(form.Value, 'token', _('SendKey / Token / Bot Token'));
		o.password = true;
		o.depends('channel', 'serverchan');
		o.depends('channel', 'pushplus');
		o.depends('channel', 'telegram');
		o = s.option(form.Value, 'tg_chat_id', _('Telegram Chat ID'));
		o.depends('channel', 'telegram');
		o = s.option(form.Value, 'webhook_url', _('机器人 Webhook URL'));
		o.placeholder = 'https://open.feishu.cn/open-apis/bot/v2/hook/...';
		o.depends('channel', 'feishu');
		o.depends('channel', 'dingtalk');
		o.depends('channel', 'custom');
		o = s.option(form.Value, 'cooldown', _('同事件防刷屏冷却时间（秒）'));
		o.datatype = 'range(30,86400)'; o.default = '300';
		o = s.option(form.Flag, 'on_outage', _('看门狗检测到断网并触发自愈时推送')); o.rmempty = false; o.default = '1';
		o = s.option(form.Flag, 'on_recover', _('外网自动恢复连通后推送')); o.rmempty = false; o.default = '1';
		o = s.option(form.Flag, 'on_auth_fail', _('网页认证登录失败（如欠费/密码错）时推送')); o.rmempty = false; o.default = '1';
		o = s.option(form.Button, '_test_notify', _('测试推送（请先点底部保存应用）'));
		o.inputtitle = _('立即发送测试通知');
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callTestNotify().then(function(r) {
				ui.addNotification(null, E('p', r && r.ok
					? ('测试推送发送成功（通道=' + r.channel + '，HTTP ' + r.http_code + '）！')
					: ('测试推送失败：' + ((r && r.error) || '请检查配置与网络连接'))), r && r.ok ? 'info' : 'warning');
			});
		};

		/* 2. Schedule */
		s = m.section(form.GridSection, 'schedule', _('定时断网 / 自动上线 / 定时重启计划'));
		bindTabSection('schedule', s);
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('启用')); o.rmempty = false;
		o = s.option(form.Value, 'comment', _('备注'));
		o = s.option(form.ListValue, 'action', _('执行动作'));
		o.value('ifdown', _('自动下线断网 (auto_ifdown)'));
		o.value('ifup', _('自动上线重拨 (auto_ifup)'));
		o.value('reboot', _('定时重启路由器'));
		o = s.option(form.ListValue, 'week', _('星期'));
		o.value('*', _('每天'));
		o.value('1', _('周一')); o.value('2', _('周二')); o.value('3', _('周三'));
		o.value('4', _('周四')); o.value('5', _('周五')); o.value('6', _('周六')); o.value('0', _('周日'));
		o = s.option(form.Value, 'hour', _('小时 (0-23)')); o.datatype = 'range(0,23)'; o.default = '6';
		o = s.option(form.Value, 'minute', _('分钟 (0-59)')); o.datatype = 'range(0,59)'; o.default = '30';

		/* 3. PPPoE Server */
		s = m.section(form.NamedSection, 'pppoe_srv', 'pppoe_srv', _('PPPoE Server 服务端（局域网接入/测试）'));
		bindTabSection('pppoe', s);
		o = s.option(form.Flag, 'enabled', _('启用 PPPoE Server')); o.rmempty = false;
		o = s.option(form.Value, 'interface', _('监听接口')); o.default = 'lan';
		o = s.option(form.Value, 'ac_name', _('AC 名称')); o.default = 'CampusWRT';
		o = s.option(form.Value, 'service_name', _('服务名称（留空接受全部）'));
		o = s.option(form.Value, 'local_ip', _('服务端隧道 IP')); o.datatype = 'ip4addr'; o.default = '10.99.0.1';
		o = s.option(form.Value, 'remote_ip', _('客户端起始分配 IP')); o.datatype = 'ip4addr'; o.default = '10.99.0.10';
		o = s.option(form.Value, 'max_sessions', _('最大并发会话数')); o.datatype = 'range(1,256)'; o.default = '32';
		o = s.option(form.Value, 'dns1', _('主 DNS')); o.datatype = 'ip4addr'; o.default = '223.5.5.5';
		o = s.option(form.Value, 'dns2', _('备 DNS')); o.datatype = 'ip4addr'; o.default = '119.29.29.29';
		o = s.option(form.Value, 'pap_user', _('拨号账号'));
		o = s.option(form.Value, 'pap_pass', _('拨号密码')); o.password = true;

		/* 4. PPPoE Relay */
		s = m.section(form.NamedSection, 'pppoe_relay', 'pppoe_relay', _('PPPoE Relay 透传中继（LAN 终端直连校园网 BAS）'));
		bindTabSection('pppoe', s);
		o = s.option(form.Flag, 'enabled', _('启用 PPPoE Relay')); o.rmempty = false;
		o = s.option(form.Value, 'server_iface', _('上行校园网接口')); o.default = 'wan';
		o = s.option(form.Value, 'client_iface', _('下行局域网接口')); o.default = 'lan';
		o = s.option(form.Value, 'max_sessions', _('最大中继会话数')); o.datatype = 'range(1,256)'; o.default = '64';
		o = s.option(form.Value, 'timeout', _('空闲超时（秒）')); o.datatype = 'range(10,3600)'; o.default = '60';

		return m.render();
	}
});
