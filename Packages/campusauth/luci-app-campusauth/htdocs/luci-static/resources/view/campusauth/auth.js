'use strict';
'require view';
'require form';
'require rpc';
'require ui';

var callStatus = rpc.declare({ object: 'luci.campusauth', method: 'status', expect: {} });
var callApplyNK = rpc.declare({ object: 'luci.campusauth', method: 'apply_netkeeper', expect: {} });
var callPortalRelay = rpc.declare({ object: 'luci.campusauth', method: 'portalrelay', params: [ 'action' ], expect: {} });
var callTestWL = rpc.declare({ object: 'luci.campusauth', method: 'test_weblogin', expect: {} });
var callTestWL2 = rpc.declare({ object: 'luci.campusauth', method: 'test_weblogin2', expect: {} });
var callTestES = rpc.declare({ object: 'luci.campusauth', method: 'test_esurfing', expect: {} });

function pill(on, label) {
	return E('span', {
		'style': 'display:inline-block;margin:2px 6px 2px 0;padding:2px 8px;border-radius:4px;font-size:12px;color:#fff;background:' + (on ? '#2e7d32' : '#607d8b')
	}, label + (on ? ': 运行中' : ': 未运行'));
}

return view.extend({
	load: function() {
		return callStatus().catch(function() { return {}; });
	},

	render: function(st) {
		var r = st.running || {};
		var inst = st.installed || {};
		var m, s, o;

		m = new form.Map('campusauth', _('校园网认证中心 (CampusAuth)'),
			_('统一集成 802.1X（MentoHUST 双级联 + MiniEAP 锐捷V3/V4）、Dr.COM（DogCom）、安朗（ATClient）、天翼/飞Young（云南/湖北）、网页自动登录、PortalRelay 中继辅助与 14 省 NetKeeper/闪讯 PPPoE 插件（x86_64 与 ARM 全通用）。'));

		s = m.section(form.NamedSection, 'mentohust', 'mentohust', _('实时运行总览'));
		s.anonymous = true;
		s.render = function() {
			return E('div', { 'class': 'cbi-section' }, [
				E('p', {}, [
					E('strong', {}, _('WAN 状态：')),
					'%s (proto: %s)'.format(st.wan_ip || 'none', st.wan_proto || 'none')
				]),
				E('div', { 'style': 'margin:6px 0' }, [
					pill(r.mentohust, 'MentoHUST'),
					pill(r.minieap, 'MiniEAP'),
					pill(r.drcom, 'Dr.COM'),
					pill(r.atclient, 'ATClient'),
					pill(r.esurfing, '天翼/飞Young'),
					pill(r.weblogin, 'WebLogin'),
					pill(r.portalrelay, 'PortalRelay'),
					pill(r.netkeeper, 'NetKeeper'),
					pill(r.watchdog, '看门狗'),
					pill(r.pppoe_server, 'PPPoE-Srv'),
					pill(r.pppoe_relay, 'PPPoE-Relay')
				]),
				E('p', { 'style': 'font-size:12px;color:#666;margin-top:6px' },
					_('已内置二进制：mentohust=%s | minieap=%s | dogcom=%s | atclient=%s | campus_netkeeper.so=%s | pppoe-server=%s | pppoe-relay=%s').format(
						inst.mentohust ? 'OK' : 'NO', inst.minieap ? 'OK' : 'NO', inst.dogcom ? 'OK' : 'NO',
						inst.atclient ? 'OK' : 'NO', inst.campus_netkeeper ? 'OK' : 'NO', inst.pppoe_server ? 'OK' : 'NO',
						inst.pppoe_relay ? 'OK' : 'NO'
					))
			]);
		};

		/* 1. MentoHUST 802.1X */
		s = m.section(form.NamedSection, 'mentohust', 'mentohust', _('1. MentoHUST 802.1X（锐捷 / 赛尔 / 双配置级联）'));
		o = s.option(form.Flag, 'enabled', _('启用 MentoHUST')); o.rmempty = false;
		o = s.option(form.Value, 'username', _('主账号'));
		o = s.option(form.Value, 'password', _('主密码')); o.password = true;
		o = s.option(form.Value, 'iface', _('主认证逻辑接口')); o.default = 'wan';
		o = s.option(form.ListValue, 'start_mode', _('组播地址'));
		o.value('0', _('0 - 标准组播')); o.value('1', _('1 - 锐捷私有')); o.value('2', _('2 - 赛尔')); o.value('3', _('3 - 广播'));
		o = s.option(form.ListValue, 'dhcp_mode', _('DHCP 方式'));
		o.value('0', _('0 - 不使用')); o.value('1', _('1 - 二次认证')); o.value('2', _('2 - 认证后')); o.value('3', _('3 - 认证前'));
		o = s.option(form.Value, 'version', _('客户端版本号')); o.default = '0.00';
		o = s.option(form.Value, 'timeout', _('超时（秒）')); o.default = '8';
		o = s.option(form.Value, 'echo_interval', _('心跳间隔（秒）')); o.default = '30';
		o = s.option(form.Value, 'data_dir', _('数据文件目录（8021x.exe 等）')); o.default = '/etc/mentohust/';
		o = s.option(form.Flag, 'enable_second', _('启用二级级联认证 (config2)')); o.rmempty = false;
		o = s.option(form.Value, 'username2', _('二级账号')); o.depends('enable_second', '1');
		o = s.option(form.Value, 'password2', _('二级密码')); o.password = true; o.depends('enable_second', '1');
		o = s.option(form.Value, 'iface2', _('二级接口')); o.default = 'wan_mb'; o.depends('enable_second', '1');

		/* 2. MiniEAP 802.1X */
		s = m.section(form.NamedSection, 'minieap', 'minieap', _('2. MiniEAP（现代锐捷 V3/V4 / H3C 802.1X）'));
		o = s.option(form.Flag, 'enabled', _('启用 MiniEAP')); o.rmempty = false;
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'iface', _('认证接口')); o.default = 'wan';
		o = s.option(form.ListValue, 'module', _('认证插件'));
		o.value('rjv3', _('rjv3 - 锐捷 V3 / V4'));
		o.value('printer', _('printer - 调试打印'));
		o = s.option(form.Value, 'heartbeat', _('心跳间隔（秒）')); o.default = '60';
		o = s.option(form.Value, 'extra_args', _('附加命令行参数'));

		/* 3. Dr.COM (DogCom) */
		s = m.section(form.NamedSection, 'drcom', 'drcom', _('3. Dr.COM 认证 (DogCom)'));
		o = s.option(form.Flag, 'enabled', _('启用 Dr.COM')); o.rmempty = false;
		o = s.option(form.ListValue, 'mode', _('认证模式'));
		o.value('dhcp', _('DHCP 版 (d-version)'));
		o.value('pppoe', _('PPPoE 版 (p-version)'));
		o = s.option(form.Value, 'iface', _('WAN 接口')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'conf_file', _('配置文件路径（可在“脚本编辑”页在线修改）')); o.default = '/etc/campusauth/dogcom.conf';

		/* 4. ATClient (AnLang) */
		s = m.section(form.NamedSection, 'atclient', 'atclient', _('4. 安朗 / 安腾认证 (ATClient UDP 3848)'));
		o = s.option(form.Flag, 'enabled', _('启用 ATClient')); o.rmempty = false;
		o = s.option(form.Value, 'iface', _('WAN 接口')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('账号'));
		o = s.option(form.Value, 'password', _('密码')); o.password = true;
		o = s.option(form.Value, 'server_ip', _('认证服务器 IP（留空自动探测）'));
		o = s.option(form.Value, 'service_type', _('服务类型（留空自动探测，如 int）'));
		o = s.option(form.Flag, 'auto_reconnect', _('断线自动重连')); o.rmempty = false;

		/* 5. ESurfing (Yunnan adial_yn & Hubei FeiYoung) */
		s = m.section(form.NamedSection, 'esurfing', 'esurfing', _('5. 天翼校园 / 飞Young（云南 adial_yn & 湖北 hubei_web）'));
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

		/* 6. Pluggable WebLogin */
		s = m.section(form.NamedSection, 'weblogin', 'weblogin', _('6. 开源网页自动登录引擎 (WebLogin)'));
		o = s.option(form.Flag, 'enabled', _('启用 WebLogin 保活')); o.rmempty = false;
		o = s.option(form.ListValue, 'preset', _('认证协议预设'));
		o.value('generic_get', _('通用 HTTP GET 模板'));
		o.value('generic_post', _('通用 HTTP POST 模板'));
		o.value('drcom_web', _('Dr.COM 网页 Portal'));
		o.value('ruijie_eportal', _('锐捷 ePortal（自动编码 queryString）'));
		o.value('srun4k', _('深澜 Srun 4000/4K 加密认证 ({SRBX1} + HMAC-MD5 + SHA1)'));
		o.value('srun', _('深澜 Srun 3000 传统明文 POST'));
		o.value('wispr', _('WISPr XML Portal'));
		o.value('custom_script', _('自定义 Shell 脚本 (/etc/campusauth/weblogin-custom.sh)'));
		o = s.option(form.Value, 'iface', _('主认证 WAN 接口（如 wan 有线口）')); o.default = 'wan';
		o = s.option(form.Value, 'username', _('主账号 ({{USER}}，自动 URL 编码)'));
		o = s.option(form.Value, 'password', _('主密码 ({{PASS}}，自动 URL 编码)')); o.password = true;
		o = s.option(form.Value, 'login_url', _('登录 URL / 深澜网关地址（支持 {{USER}} {{PASS}} {{WAN_IP}} {{WAN_MAC}} {{REDIRECT_URL}} {{QUERY}} {{QUERY_ENC}}）'));
		o = s.option(form.Value, 'srun_ac_id', _('深澜 Srun 4K ac_id（默认 1，302 重定向含 ac_id 时自动识别）'));
		o.default = '1';
		o.depends('preset', 'srun4k');
		o = s.option(form.Value, 'post_data', _('POST 表单数据'));
		o = s.option(form.Value, 'check_url', _('连通性探测 URL')); o.default = 'http://connect.rom.miui.com/generate_204';
		o = s.option(form.Value, 'check_interval', _('保活间隔（秒）')); o.default = '60';
		o = s.option(form.Button, '_test_wl', _('立即测试主口 WebLogin'));
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callTestWL().then(function(res) {
				ui.addNotification(null, E('p', res.ok ? _('主口 WebLogin 已执行，详见日志页。') : _('主口 WebLogin 执行失败，请检查配置与日志。')), res.ok ? 'info' : 'warning');
			});
		};
		o = s.option(form.Flag, 'enable_second', _('启用双 WAN 副口并发网页认证（有线 + 校园 Wi-Fi 推荐）'),
			_('副口自动绑定 curl --interface 并使用 Android 移动端 UA 认证校园 Wi-Fi；留空副账号/URL 将自动继承主口配置（适合 1 账号 2 终端校园网）。'));
		o.rmempty = false;
		o = s.option(form.Value, 'iface2', _('副认证接口（如 wan_mb / wwan / trm_wwan）')); o.default = 'wan_mb'; o.depends('enable_second', '1');
		o = s.option(form.Value, 'username2', _('副账号（留空继承主账号）')); o.depends('enable_second', '1');
		o = s.option(form.Value, 'password2', _('副密码（留空继承主密码）')); o.password = true; o.depends('enable_second', '1');
		o = s.option(form.Value, 'login_url2', _('副口登录 URL（留空继承主口）')); o.depends('enable_second', '1');
		o = s.option(form.Value, 'post_data2', _('副口 POST 数据（留空继承主口）')); o.depends('enable_second', '1');
		o = s.option(form.Value, 'user_agent2', _('副口认证 User-Agent（默认 Android 15）')); o.depends('enable_second', '1');
		o = s.option(form.Button, '_test_wl2', _('立即测试副口 WebLogin'));
		o.inputstyle = 'apply';
		o.depends('enable_second', '1');
		o.onclick = function() {
			return callTestWL2().then(function(res) {
				ui.addNotification(null, E('p', res.ok ? _('副口 WebLogin 已执行，详见 weblogin2 日志。') : _('副口 WebLogin 执行失败，请检查副口 IP 与日志。')), res.ok ? 'info' : 'warning');
			});
		};

		/* 7. PortalRelay */
		s = m.section(form.NamedSection, 'portalrelay', 'portalrelay', _('7. PortalRelay 网页认证辅助（限时放行）'));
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

		/* 8. NetKeeper / ShanXun */
		s = m.section(form.NamedSection, 'netkeeper', 'netkeeper', _('8. NetKeeper / 闪讯多省 PPPoE 特殊拨号（pppd 2.5+ 原生插件）'));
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
		o = s.option(form.Value, 'custom_radius', _('自定义 RADIUS 密钥（可选，覆盖省区默认）'));
		o = s.option(form.Button, '_apply_nk', _('保存后一键应用到 WAN 接口'));
		o.inputstyle = 'apply';
		o.onclick = function() {
			return callApplyNK().then(function() {
				ui.addNotification(null, E('p', _('已将 NetKeeper 拨号配置写入 network 并触发重拨。')), 'info');
			});
		};

		return m.render();
	}
});
