'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require ui';
'require poll';
'require campusauth.ui as caui';

var callStatus = rpc.declare({ object: 'luci.campusauth', method: 'status', expect: {} });
var callApplyNK = rpc.declare({ object: 'luci.campusauth', method: 'apply_netkeeper', expect: {} });
var callPortalRelay = rpc.declare({ object: 'luci.campusauth', method: 'portalrelay', params: [ 'action' ], expect: {} });
var callTestWL = rpc.declare({ object: 'luci.campusauth', method: 'test_weblogin', expect: {} });
var callTestWL2 = rpc.declare({ object: 'luci.campusauth', method: 'test_weblogin2', expect: {} });
var callTestES = rpc.declare({ object: 'luci.campusauth', method: 'test_esurfing', expect: {} });
var callDetectPortal = rpc.declare({ object: 'luci.campusauth', method: 'detect_portal', params: [ 'iface' ], expect: {} });

var PROTOS = [
	{ id: 'weblogin',    label: 'WebLogin 网页登录',    runKey: 'weblogin' },
	{ id: 'mentohust',   label: 'MentoHUST (锐捷/赛尔)', runKey: 'mentohust' },
	{ id: 'minieap',     label: 'MiniEAP (锐捷 V3/V4)',  runKey: 'minieap' },
	{ id: 'drcom',       label: 'Dr.COM (DogCom)',       runKey: 'drcom' },
	{ id: 'esurfing',    label: '天翼 / 飞Young',        runKey: 'esurfing' },
	{ id: 'atclient',    label: '安朗 ATClient',         runKey: 'atclient' },
	{ id: 'netkeeper',   label: 'NetKeeper 闪讯',        runKey: 'netkeeper' },
	{ id: 'portalrelay', label: 'PortalRelay 限时辅助',  runKey: 'portalrelay' }
];

return view.extend({
	load: function() {
		return Promise.all([
			callStatus().catch(function() { return {}; }),
			uci.load('campusauth').catch(function() {})
		]);
	},

	render: function(loaded) {
		caui.injectCss();
		var st = loaded[0] || {};
		var m, s, o;

		var activeProto = 'weblogin';
		for (var i = 0; i < PROTOS.length; i++) {
			var p = PROTOS[i];
			if ((st.running && st.running[p.runKey]) || uci.get('campusauth', p.id, 'enabled') === '1') {
				activeProto = p.id;
				break;
			}
		}

		var renderOverview = function(cur) {
			var r = cur.running || {};
			var inst = cur.installed || {};
			var activeList = [];
			PROTOS.forEach(function(item) {
				if (r[item.runKey]) activeList.push(item.label);
			});
			if (r.esurfingclient) activeList.push('广东天翼 ESurfingClient');
			if (cur.multidial && cur.multidial.enabled) {
				var mdTot = Number(cur.multidial.total_lines) || 0;
				var mdOn = Number(cur.multidial.online) || 0;
				activeList.push('单线多拨 (' + mdOn + '/' + mdTot + ' 在线)');
			}
			if (r.watchdog) activeList.push('断网看门狗');
			if (r.pppoe_server) activeList.push('PPPoE-Srv');
			if (r.pppoe_relay) activeList.push('PPPoE-Relay');

			var binKeys = [
				['mentohust', 'mentohust'],
				['minieap', 'minieap'],
				['dogcom', 'dogcom'],
				['atclient', 'atclient'],
				['esurfingclient', 'esurfingclient'],
				['campusmwan', 'mwan-core'],
				['campus_netkeeper', 'netkeeper.so'],
				['pppoe_server', 'pppoe-srv'],
				['pppoe_relay', 'pppoe-relay']
			];

			return E('div', { 'class': 'cw-page' }, [
				E('div', { 'class': 'cw-hero' }, [
					E('div', {}, [
						E('div', { 'class': 'cw-hero-title' }, _('校园网认证中心 (CampusAuth)')),
						E('p', { 'class': 'cw-hero-desc' }, _('点击下方协议标签按需配置对应校园网客户端，所有协议共享底层保活与断网自愈体系。'))
					]),
					E('div', { 'class': 'cw-hero-actions' }, [
						caui.pill(cur.wan_ip && cur.wan_ip !== 'none' ? 'ok' : 'warn',
							'WAN: ' + (cur.wan_ip || '未获 IP') + ' (' + (cur.wan_proto || '-') + ')'),
						E('button', {
							'type': 'button',
							'class': 'cbi-button cbi-button-apply',
							'click': function() { runPortalDetect(); }
						}, _('🔍 自动探测校园网')),
						E('a', {
							'class': 'cbi-button cbi-button-neutral',
							'href': L.url('admin', 'network', 'campusmwan')
						}, _('单线多拨 / 多线分流 →')),
						E('a', {
							'class': 'cbi-button cbi-button-action',
							'href': L.url('admin', 'services', 'campusauth', 'files')
						}, _('查看认证日志 →'))
					])
				]),
				E('div', { 'class': 'cw-card' }, [
					E('div', { 'class': 'cw-toolbar', 'style': 'margin-bottom:8px;' }, [
						E('div', { 'class': 'cw-chips' }, [
							E('span', { 'style': 'font-size:12px;font-weight:700;margin-right:4px;' }, _('当前运行：')),
							activeList.length
								? E('span', { 'class': 'cw-chips' }, activeList.map(function(n) { return caui.pill('ok', n); }))
								: caui.pill('muted', '暂无后台认证进程（按需在下方启用）', false)
						])
					]),
					E('div', { 'class': 'cw-chips' }, [
						E('span', { 'style': 'font-size:12px;opacity:.7;margin-right:4px;' }, _('已内置组件：'))
					].concat(binKeys.map(function(bk) {
						return caui.pill(inst[bk[0]] ? 'info' : 'muted', bk[1], false);
					})))
				])
			]);
		};

		var overviewHost = E('div', {}, [renderOverview(st)]);
		poll.add(function() {
			if (document.hidden) return Promise.resolve();
			return callStatus().then(function(cur) {
				overviewHost.innerHTML = '';
				overviewHost.appendChild(renderOverview(cur || {}));
			}).catch(function() {});
		}, 5);

		var segBtns = {};
		var secNodes = {};

		var selectProto = function(pid) {
			activeProto = pid;
			PROTOS.forEach(function(item) {
				var btn = segBtns[item.id];
				if (btn) btn.className = 'cw-segbtn' + (item.id === pid ? ' active' : '');
				var nodes = secNodes[item.id] || [];
				for (var j = 0; j < nodes.length; j++)
					nodes[j].style.display = (item.id === pid) ? '' : 'none';
			});
		};

		var runPortalDetect = function() {
			ui.showModal(_('正在探测校园网认证协议...'), [
				E('p', { 'class': 'spinning' }, _('正在通过 WAN 口发起 204 探针并解析重定向/认证页特征（约 2–5 秒）...'))
			]);
			callDetectPortal('wan').then(function(res) {
				res = res || {};
				var body = [
					E('div', { 'style': 'display:grid;gap:8px;margin:8px 0 14px;font-size:13px;' }, [
						E('div', {}, [E('strong', {}, '识别结果：'), E('span', {}, res.label || '未知')]),
						E('div', {}, [E('strong', {}, '探测状态：'), E('code', {}, 'HTTP ' + (res.http_code || '000'))]),
						res.redirect_url ? E('div', { 'style': 'word-break:break-all;' }, [E('strong', {}, '捕获重定向：'), E('code', {}, res.redirect_url)]) : E('span', {}),
						res.login_url ? E('div', { 'style': 'word-break:break-all;' }, [E('strong', {}, '推荐网关：'), E('code', {}, res.login_url)]) : E('span', {}),
						E('p', { 'style': 'opacity:.85;margin:4px 0 0;line-height:1.5;' }, res.hint || '')
					])
				];
				var btns = [E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('关闭'))];
				if (res.recommend_tab === 'esurfingclient') {
					btns.push(' ');
					btns.push(E('a', {
						'class': 'cbi-button cbi-button-apply',
						'href': L.url('admin', 'services', 'campusauth', 'esurfingclient')
					}, _('前往「广东天翼 (ESurfing)」→')));
					btns.push(' ');
					btns.push(E('a', {
						'class': 'cbi-button cbi-button-positive',
						'href': L.url('admin', 'network', 'campusmwan')
					}, _('前往单线多拨 →')));
				} else if (res.recommend_tab === 'weblogin' && res.preset) {
					btns.push(' ');
					btns.push(E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							uci.set('campusauth', 'weblogin', 'preset', res.preset);
							if (res.login_url) uci.set('campusauth', 'weblogin', 'login_url', res.login_url);
							if (res.srun_ac_id) uci.set('campusauth', 'weblogin', 'srun_ac_id', res.srun_ac_id);
							uci.save().then(function() {
								ui.hideModal();
								ui.addNotification(null, E('p', _('已自动填入 WebLogin 预设 (' + res.preset + ') 与网关地址，请填写账号密码并保存应用。')), 'info');
								window.location.reload();
							});
						}
					}, _('一键填入 WebLogin 模板')));
				} else if (res.recommend_tab) {
					btns.push(' ');
					btns.push(E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							ui.hideModal();
							selectProto(res.recommend_tab);
						}
					}, _('切换到推荐标签页')));
				}
				body.push(E('div', { 'class': 'right' }, btns));
				ui.showModal(_('校园网协议自动探测结果'), body);
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', _('探测失败：') + String(err)), 'error');
			});
		};

		var bindProtoSection = function(pid, sec) {
			var origRender = sec.render.bind(sec);
			sec.render = function() {
				return Promise.resolve(origRender.apply(this, arguments)).then(function(el) {
					if (!secNodes[pid]) secNodes[pid] = [];
					secNodes[pid].push(el);
					if (el && el.style)
						el.style.display = (pid === activeProto) ? '' : 'none';
					return el;
				});
			};
		};

		var segBar = E('div', { 'class': 'cw-page' }, [
			E('div', { 'class': 'cw-segbar' }, PROTOS.map(function(item) {
				var isLive = (st.running && st.running[item.runKey]) || uci.get('campusauth', item.id, 'enabled') === '1';
				var btn = E('button', {
					'type': 'button',
					'class': 'cw-segbtn' + (item.id === activeProto ? ' active' : ''),
					'click': function() { selectProto(item.id); }
				}, isLive ? [E('span', { 'class': 'cw-segdot' }), E('span', {}, item.label)] : [E('span', {}, item.label)]);
				segBtns[item.id] = btn;
				return btn;
			}))
		]);

		m = new form.Map('campusauth');

		s = m.section(form.NamedSection, 'mentohust', '_overview');
		s.anonymous = true;
		s.render = function() {
			return E('div', {}, [overviewHost, segBar]);
		};

		/* 1. WebLogin */
		s = m.section(form.NamedSection, 'weblogin', 'weblogin', _('开源网页自动登录引擎 (WebLogin)'));
		bindProtoSection('weblogin', s);
		s.tab('wl_main', _('主口认证'));
		s.tab('wl_dual', _('双 WAN 副口并发认证'));

		o = s.taboption('wl_main', form.Flag, 'enabled', _('启用 WebLogin 保活')); o.rmempty = false;
		o = s.taboption('wl_main', form.ListValue, 'preset', _('认证协议预设'));
		o.value('generic_get', _('通用 HTTP GET 模板'));
		o.value('generic_post', _('通用 HTTP POST 模板'));
		o.value('drcom_web', _('Dr.COM 网页 Portal'));
		o.value('ruijie_eportal', _('锐捷 ePortal（自动编码 queryString）'));
		o.value('srun4k', _('深澜 Srun 4000/4K 加密认证 ({SRBX1} + HMAC-MD5 + SHA1)'));
		o.value('srun', _('深澜 Srun 3000 传统明文 POST'));
		o.value('wispr', _('WISPr XML Portal'));
		o.value('custom_script', _('自定义 Shell 脚本 (/etc/campusauth/weblogin-custom.sh)'));
		o = s.taboption('wl_main', form.Value, 'iface', _('主认证 WAN 接口')); o.default = 'wan';
		o = s.taboption('wl_main', form.Value, 'username', _('主账号 ({{USER}}，自动 URL 编码)'));
		o = s.taboption('wl_main', form.Value, 'password', _('主密码 ({{PASS}}，自动 URL 编码)')); o.password = true;
		o = s.taboption('wl_main', form.Value, 'login_url', _('登录 URL / 认证网关地址'),
			_('支持变量：{{USER}} {{PASS}} {{WAN_IP}} {{WAN_MAC}} {{REDIRECT_URL}} {{QUERY}} {{QUERY_ENC}}'));
		o = s.taboption('wl_main', form.Value, 'srun_ac_id', _('深澜 Srun 4K ac_id（默认 1，302 重定向自动识别）'));
		o.default = '1'; o.depends('preset', 'srun4k');
		o = s.taboption('wl_main', form.Value, 'post_data', _('POST 表单数据'));
		o = s.taboption('wl_main', form.Value, 'check_url', _('连通性探测 URL')); o.default = 'http://connect.rom.miui.com/generate_204';
		o = s.taboption('wl_main', form.Value, 'check_interval', _('保活检测间隔（秒）')); o.default = '60';
		o = s.taboption('wl_main', form.Button, '_test_wl', _('立即测试主口 WebLogin'));
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callTestWL().then(function(res) {
				ui.addNotification(null, E('p', res.ok ? _('主口 WebLogin 已执行，详见日志页。') : _('主口 WebLogin 执行失败，请检查配置与日志。')), res.ok ? 'info' : 'warning');
			});
		};

		o = s.taboption('wl_dual', form.Flag, 'enable_second', _('启用双 WAN 副口并发网页认证'),
			_('副口自动使用 Android 移动端 UA 认证校园 Wi-Fi；留空副账号/URL 将自动继承主口配置。'));
		o.rmempty = false;
		o = s.taboption('wl_dual', form.Value, 'iface2', _('副认证接口（如 wan_mb / wwan）')); o.default = 'wan_mb'; o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Value, 'username2', _('副账号（留空继承主账号）')); o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Value, 'password2', _('副密码（留空继承主密码）')); o.password = true; o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Value, 'login_url2', _('副口登录 URL（留空继承主口）')); o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Value, 'post_data2', _('副口 POST 数据（留空继承主口）')); o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Value, 'user_agent2', _('副口认证 User-Agent（默认 Android 15）')); o.depends('enable_second', '1');
		o = s.taboption('wl_dual', form.Button, '_test_wl2', _('立即测试副口 WebLogin'));
		o.inputstyle = 'apply'; o.depends('enable_second', '1');
		o.onclick = function() {
			return callTestWL2().then(function(res) {
				ui.addNotification(null, E('p', res.ok ? _('副口 WebLogin 已执行，详见 weblogin2 日志。') : _('副口 WebLogin 执行失败，请检查副口 IP 与日志。')), res.ok ? 'info' : 'warning');
			});
		};

		/* 2. MentoHUST */
		s = m.section(form.NamedSection, 'mentohust', 'mentohust', _('MentoHUST 802.1X（锐捷 / 赛尔 / 双配置级联）'));
		bindProtoSection('mentohust', s);
		s.tab('mh_main', _('主认证配置'));
		s.tab('mh_adv', _('协议参数与二级级联'));
		o = s.taboption('mh_main', form.Flag, 'enabled', _('启用 MentoHUST')); o.rmempty = false;
		o = s.taboption('mh_main', form.Value, 'username', _('主账号'));
		o = s.taboption('mh_main', form.Value, 'password', _('主密码')); o.password = true;
		o = s.taboption('mh_main', form.Value, 'iface', _('主认证逻辑接口')); o.default = 'wan';
		o = s.taboption('mh_main', form.ListValue, 'start_mode', _('组播地址'));
		o.value('0', _('0 - 标准组播')); o.value('1', _('1 - 锐捷私有')); o.value('2', _('2 - 赛尔')); o.value('3', _('3 - 广播'));
		o = s.taboption('mh_main', form.ListValue, 'dhcp_mode', _('DHCP 方式'));
		o.value('0', _('0 - 不使用')); o.value('1', _('1 - 二次认证')); o.value('2', _('2 - 认证后')); o.value('3', _('3 - 认证前'));
		o = s.taboption('mh_adv', form.Value, 'version', _('客户端版本号')); o.default = '0.00';
		o = s.taboption('mh_adv', form.Value, 'timeout', _('超时（秒）')); o.default = '8';
		o = s.taboption('mh_adv', form.Value, 'echo_interval', _('心跳间隔（秒）')); o.default = '30';
		o = s.taboption('mh_adv', form.Value, 'data_dir', _('数据文件目录（8021x.exe 等）')); o.default = '/etc/mentohust/';
		o = s.taboption('mh_adv', form.Flag, 'enable_second', _('启用二级级联认证 (config2)')); o.rmempty = false;
		o = s.taboption('mh_adv', form.Value, 'username2', _('二级账号')); o.depends('enable_second', '1');
		o = s.taboption('mh_adv', form.Value, 'password2', _('二级密码')); o.password = true; o.depends('enable_second', '1');
		o = s.taboption('mh_adv', form.Value, 'iface2', _('二级接口')); o.default = 'wan_mb'; o.depends('enable_second', '1');

		/* 3. MiniEAP */
		s = m.section(form.NamedSection, 'minieap', 'minieap', _('MiniEAP（现代锐捷 V3/V4 / H3C 802.1X）'));
		bindProtoSection('minieap', s);
		o = s.option(form.Flag, 'enabled', _('启用 MiniEAP')); o.rmempty = false;
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'iface', _('认证接口')); o.default = 'wan';
		o = s.option(form.ListValue, 'module', _('认证插件'));
		o.value('rjv3', _('rjv3 - 锐捷 V3 / V4'));
		o.value('printer', _('printer - 调试打印'));
		o = s.option(form.Value, 'heartbeat', _('心跳间隔（秒）')); o.default = '60';
		o = s.option(form.Value, 'extra_args', _('附加命令行参数'));

		/* 4. Dr.COM */
		s = m.section(form.NamedSection, 'drcom', 'drcom', _('Dr.COM 认证 (DogCom)'));
		bindProtoSection('drcom', s);
		o = s.option(form.Flag, 'enabled', _('启用 Dr.COM')); o.rmempty = false;
		o = s.option(form.ListValue, 'mode', _('认证模式'));
		o.value('dhcp', _('DHCP 版 (d-version)'));
		o.value('pppoe', _('PPPoE 版 (p-version)'));
		o = s.option(form.Value, 'iface', _('WAN 接口')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'conf_file', _('配置文件路径（可在“脚本编辑与日志”在线修改）')); o.default = '/etc/campusauth/dogcom.conf';

		/* 5. ESurfing */
		s = m.section(form.NamedSection, 'esurfing', 'esurfing', _('天翼校园 / 飞Young（云南 & 湖北 WISPr；广东天翼请使用上方「广东天翼 (ESurfing)」标签页，多拨请前往「CampusMWAN 多线与多拨」）'));
		bindProtoSection('esurfing', s);
		o = s.option(form.Button, '_open_esurfingclient', _('广东天翼校园客户端 (ESurfingClient-CVersion)'),
			_('广东高校电信天翼加密认证（单线配置 / 时间窗 / 服务器设置）已整合至认证中心子标签页。'));
		o.inputtitle = _('前往「广东天翼 (ESurfing)」标签页 →');
		o.inputstyle = 'action';
		o.onclick = function() {
			window.location.href = L.url('admin', 'services', 'campusauth', 'esurfingclient');
		};
		o = s.option(form.Button, '_open_multidial', _('广东天翼单线多拨（已统一并入 CampusMWAN）'),
			_('填完账号密码一键自动创建 macvlan 虚拟网口、运行认证并接管 eBPF 负载均衡。'));
		o.inputtitle = _('前往「网络 → CampusMWAN 多线与多拨」→');
		o.inputstyle = 'apply';
		o.onclick = function() {
			window.location.href = L.url('admin', 'network', 'campusmwan');
		};
		o = s.option(form.Flag, 'enabled', _('启用天翼/飞Young认证')); o.rmempty = false;
		o = s.option(form.ListValue, 'profile', _('省区协议模板'));
		o.value('hubei_mac', _('湖北飞Young - Mac/WISPr 版 (!^Mswx0)'));
		o.value('hubei_android', _('湖北飞Young - Android 版 (!^Adcm0)'));
		o.value('yunnan_web', _('云南天翼/掌上大学 - Web 版 (!^B6EA)'));
		o.value('yunnan_pppoe', _('云南天翼 - PPPoE 前缀拨号 (!^B6EA)'));
		o.value('yunnan_dhcp_pppoe', _('云南天翼 - 先切 DHCP 认证再自动切回 PPPoE'));
		o.value('generic_wispr', _('通用标准 WISPr XML Portal'));
		o = s.option(form.Value, 'iface', _('WAN 接口')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'probe_url', _('重定向探测 URL')); o.default = 'http://www.baidu.com/';
		o = s.option(form.Value, 'check_interval', _('保活检测间隔（秒）')); o.default = '60';
		o = s.option(form.Button, '_test_es', _('立即测试登录'));
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callTestES().then(function(res) {
				ui.addNotification(null, E('p', res.ok ? _('天翼/飞Young 登录测试成功，详见日志页。') : _('登录未返回成功状态，请检查日志页。')), res.ok ? 'info' : 'warning');
			});
		};

		/* 6. ATClient */
		s = m.section(form.NamedSection, 'atclient', 'atclient', _('安朗 / 安腾认证 (ATClient UDP 3848)'));
		bindProtoSection('atclient', s);
		o = s.option(form.Flag, 'enabled', _('启用 ATClient')); o.rmempty = false;
		o = s.option(form.Value, 'iface', _('WAN 接口')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'server_ip', _('认证服务器 IP（留空自动探测）'));
		o = s.option(form.Value, 'service_type', _('服务类型（留空自动探测，如 int）'));
		o = s.option(form.Flag, 'auto_reconnect', _('断线自动重连')); o.rmempty = false;

		/* 7. NetKeeper */
		s = m.section(form.NamedSection, 'netkeeper', 'netkeeper', _('NetKeeper / 闪讯多省 PPPoE 特殊拨号 (pppd 2.5+ 原生插件)'));
		bindProtoSection('netkeeper', s);
		o = s.option(form.Flag, 'enabled', _('启用 NetKeeper 协议')); o.rmempty = false;
		o = s.option(form.Value, 'iface', _('目标 WAN 接口')); o.default = 'wan';
		o = s.option(form.ListValue, 'province', _('省区算法'));
		o.value('chongqing', _('重庆 (cqxinliradius002)'));
		o.value('chongqing0094', _('重庆 0094 (xianxinli1radius)'));
		o.value('chongqing4', _('重庆 V4 (prefix 1)'));
		o.value('hubei', _('湖北 (hubtxinli01)'));
		o.value('zhejiang_xiaoyuan', _('浙江校园闪讯 (singlenet01)'));
		o.value('zhejiang_qiye', _('浙江企业闪讯 (zjxinlisx02)'));
		o.value('shandong', _('山东移动 (shandongmobile13)'));
		o.value('shandong49', _('山东移动 4.9'));
		o.value('hebei', _('河北网通 (hebeicncxinli002)'));
		o.value('shanxi', _('山西翼讯 (sh_xi@xiaoyuan01)'));
		o.value('gansu', _('甘肃电信 (xiaoyuanyixun001)'));
		o.value('ningxia', _('宁夏电信 (n_x@xiaoyuanwang)'));
		o.value('xinjiang', _('新疆 (xinjiang@0724)'));
		o.value('qinghai', _('青海 (shd@xiaoyuan0002)'));
		o.value('hainan', _('海南 (hainanxinli001)'));
		o = s.option(form.Value, 'username', _('原始宽带账号'));
		o = s.option(form.Value, 'password', _('宽带密码')); o.password = true;
		o = s.option(form.ListValue, 'auth_proto', _('认证方式'));
		o.value('auto', _('自动 (Auto)')); o.value('pap', _('强制 PAP')); o.value('chap', _('强制 CHAP'));
		o = s.option(form.Flag, 'wait_8021x', _('等待 802.1X 认证成功后再拨号')); o.rmempty = false;
		o = s.option(form.Value, 'custom_radius', _('自定义 RADIUS 密钥（可选）'));
		o = s.option(form.Button, '_apply_nk', _('保存后一键应用到 WAN 接口'));
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callApplyNK().then(function() {
				ui.addNotification(null, E('p', _('已将 NetKeeper 拨号配置写入 network 并触发重拨。')), 'info');
			});
		};

		/* 8. PortalRelay */
		s = m.section(form.NamedSection, 'portalrelay', 'portalrelay', _('PortalRelay 网页认证辅助（限时放行）'));
		bindProtoSection('portalrelay', s);
		o = s.option(form.Flag, 'enabled', _('启用认证辅助')); o.rmempty = false;
		o = s.option(form.Value, 'client_ip', _('放行客户端 LAN IP（留空则临时暂停全网防检测）'));
		o.datatype = 'ip4addr';
		o = s.option(form.Value, 'duration', _('自动恢复倒计时（秒）')); o.default = '300';
		o = s.option(form.Button, '_pr_start', _('立即开启限时认证窗口'));
		o.inputstyle = 'action';
		o.onclick = function() {
			return callPortalRelay('start').then(function() {
				ui.addNotification(null, E('p', _('PortalRelay 限时放行窗口已开启，到期自动恢复 CampusGuard 防检测。')), 'info');
			});
		};

		return m.render();
	}
});
