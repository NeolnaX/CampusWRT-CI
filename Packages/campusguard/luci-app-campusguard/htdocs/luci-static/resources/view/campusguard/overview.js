'use strict';
'require view';
'require form';
'require rpc';
'require poll';

var callStatus = rpc.declare({
	object: 'luci.campusguard',
	method: 'status',
	expect: {}
});

return view.extend({
	load: function() {
		return callStatus().catch(function() { return {}; });
	},

	render: function(st) {
		var m, s, o;

		m = new form.Map('campusguard', _('CampusGuard 校园网防检测中心'),
			_('跨架构（x86_64 虚拟机 / ARM 路由器）原生防检测编排引擎，集成 UARF (NeolnaX/ua2f-rs) Rust 多核 NFQUEUE + Aya eBPF TCX、DPI 抗检测、DHCP 指纹伪装、双终端分流与协议防泄漏。'));

		var renderStatusBox = function(cur) {
			return E('div', { 'class': 'table' }, [
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('平台与内核')),
					E('div', { 'class': 'td left' }, '%s / Linux %s (CC: %s)'.format(cur.arch || '-', cur.kernel || '-', cur.sysctl_cc || '-'))
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('核心引擎 (UARF)')),
					E('div', { 'class': 'td left' },
						'uarf-core: %s (NFQ=%s) | eBPF JIT: %s | Aya TCX: %s | nftables: %s'.format(
							cur.uarf_running ? '运行中' : '未运行',
							cur.nfq_bound || 0,
							cur.ebpf_jit ? '已开启' : '未开启',
							cur.ebpf_tc_active ? '已挂载' : '未挂载',
							cur.nft_campusguard ? '已生效' : '未加载'
						))
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('WAN / DHCP 指纹')),
					E('div', { 'class': 'td left' },
						'PC WAN: %s (%s) | Mobile WAN: %s (%s) | VendorID: %s'.format(
							cur.wan_pc_dev || 'none', cur.wan_pc_ip || '-',
							cur.wan_mb_dev || 'none', cur.wan_mb_ip || '-',
							cur.dhcp_vendorid || 'none'
						))
				])
			]);
		};

		var statusHost = E('div', { 'class': 'cbi-section', 'id': 'cg-overview-status' }, [
			renderStatusBox(st || {})
		]);
		poll.add(function() {
			return callStatus().then(function(cur) {
				statusHost.innerHTML = '';
				statusHost.appendChild(renderStatusBox(cur || {}));
			}).catch(function() {});
		}, 5);

		s = m.section(form.NamedSection, 'main', 'main', _('运行状态'));
		s.anonymous = true;
		s.render = function() {
			return statusHost;
		};

		s = m.section(form.NamedSection, 'main', 'main', _('核心策略'));
		s.tab('general', _('防检测与 UA'));
		s.tab('protocol', _('DNS / NTP / 防泄漏'));
		s.tab('dhcp', _('DHCP 指纹'));

		o = s.taboption('general', form.Flag, 'enabled', _('启用 CampusGuard'));
		o.rmempty = false;

		o = s.taboption('general', form.ListValue, 'mode', _('工作模式'));
		o.value('single_pc', _('单终端伪装 - Windows PC（TTL 128 + PC UA + Win DHCP）'));
		o.value('single_mb', _('单终端伪装 - Android 手机（TTL 64 + Mobile UA + Android DHCP）'));
		o.value('dual_split', _('双终端智能分流（类模式 8/9：PC→WAN1 TTL128 / 手机→WAN2 TTL64）'));

		o = s.taboption('general', form.Flag, 'ebpf_offload', _('启用 eBPF TC 出口加速'),
			_('Linux 5.15+ 内核态线速处理 IPID / TCP Timestamp / TCP Window，x86_64 与 ARM64 通用。'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ttl_enabled', _('统一出口 TTL'));
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'ttl_value', _('单终端目标 TTL'));
		o.datatype = 'range(1,255)';
		o.default = '128';
		o.depends('mode', 'single_pc');
		o.depends('mode', 'single_mb');

		o = s.taboption('general', form.Flag, 'tracert_passthrough', _('放行 Tracert 探测包（保留 TTL <= 32）'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ipid_enabled', _('IPID 归一化'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'tcpts_strip', _('清除 TCP Timestamps'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'tcpwin_norm', _('TCP 初始窗口归一化'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'dscp_zero', _('出站 DSCP 归零（CS0）'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'icmp_filter', _('拦截 ICMP Unreachable / Redirect 泄漏'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ua_enabled', _('启用 HTTP User-Agent 流式改写（UARF / ua2f-rs）'));
		o.rmempty = false;

		o = s.taboption('general', form.ListValue, 'ua_mode', _('UA 改写模式'));
		o.value('custom', _('自定义终端 UA 模板（等长原地替换）'));
		o.value('f_fill', _('等长 \'F\' 零指纹填充（推荐防特征）'));

		o = s.taboption('general', form.Value, 'uarf_queues', _('NFQUEUE 总工作线程数（双终端模式下按主/副口均分）'));
		o.datatype = 'range(1,16)';
		o.default = '4';

		o = s.taboption('general', form.ListValue, 'nfq_fail_open', _('NFQUEUE 容错策略'),
			_('控制 uarf-core 重载瞬间的队列行为：严格校园网可选“宁丢包不漏原始 UA”。'));
		o.value('1', _('不断网优先（队列繁忙/重载时 bypass 放行，默认）'));
		o.value('0', _('严格零泄漏（队列未就绪时丢弃明文包，绝不漏出原始 UA）'));
		o.default = '1';

		o = s.taboption('general', form.Value, 'pc_ua', _('PC 端伪装 User-Agent'));
		o = s.taboption('general', form.Value, 'mb_ua', _('移动端伪装 User-Agent'));

		o = s.taboption('general', form.Flag, 'desync_reorder', _('DPI 抗检测：首包乱序分片 (desync_reorder)'),
			_('将首包 TCP 载荷拆分为两段并乱序发送（后段先发、前段后发），绕过旁路 DPI 深度包识别。'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'desync_inject', _('DPI 抗检测：低 TTL 伪包注入 (desync_inject)'),
			_('在回复 SYN-ACK 时注入低 TTL 错校验和伪包迷惑旁路 DPI，对真实服务器零影响。'));
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'desync_inject_ttl', _('伪包注入 TTL (1-8)'));
		o.datatype = 'range(1,8)';
		o.default = '3';
		o.depends('desync_inject', '1');

		o = s.taboption('general', form.Value, 'desync_ports', _('DPI Desync 作用端口（逗号分隔，留空全端口）'));
		o.default = '80,443';

		o = s.taboption('general', form.ListValue, 'flow_offload_mode', _('硬件加速 / Flow Offloading 兼容模式'),
			_('“智能选择性硬件/软件卸载”仅放行已通过 UARF 验真的非 HTTP 大流量与游戏 CDN，并自动将软件栈出口 TTL 对齐至 127/63 以消除同源 IP 的 TTL 差值。若学校严查固定 TTL=128 与全包 IPID=0，请保持默认的“严格防检测”。'));
		o.value('strict', _('严格防检测（关闭全局流卸载，全量走 eBPF/nftables，最稳妥）'));
		o.value('selective_hw', _('智能选择性硬件卸载（兼容 MTK PPE 与高通 qca_ppe，仅加速非 HTTP 大流量/游戏）'));
		o.value('selective_sw', _('智能选择性软件卸载（适用于 X86 / Rockchip 等无 PPE 平台）'));
		o.value('passthrough', _('不干预（跟随系统防火墙 Flow Offloading / NSS 设置）'));
		o.default = 'strict';

		o = s.taboption('general', form.Value, 'flow_offload_min_bytes', _('选择性卸载触发字节阈值（字节）'),
			_('普通非 HTTP 加密流超过该字节数后再交由硬件/软件 flowtable 接管（默认 524288 = 512 KB，保障握手与首包 DPI 防检测期完整过软件栈；游戏 CDN 命中后即时卸载）。设为 0 则确认非 HTTP 后立即卸载。'));
		o.datatype = 'uinteger';
		o.default = '524288';
		o.depends('flow_offload_mode', 'selective_hw');
		o.depends('flow_offload_mode', 'selective_sw');

		o = s.taboption('protocol', form.Flag, 'dns_hijack', _('劫持局域网 UDP/53 到本机 dnsmasq'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'dns_block_tcp53', _('阻断局域网 TCP/53 与 DoT(853) 绕行'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'dns_block_httpdns', _('阻断 App HttpDNS 与公共 DoH 绕行'),
			_('向常见 App HttpDNS 及浏览器/系统 DoH 引导域名返回 NXDOMAIN，并即时拒绝局域网直连公共 DNS 80/443，强制回退至路由器本地 dnsmasq（不影响路由器自身 DoH 上游）。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'dns_filter_aaaa', _('过滤 AAAA (IPv6) DNS 解析'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'dns_telemetry_block', _('屏蔽常见终端埋点与多设备特征域名'));
		o.rmempty = false;

		o = s.taboption('protocol', form.ListValue, 'dns_upstream_mode', _('DNS 上游解析模式'),
			_('若学校有大量非 .edu.cn 的冷门校内域名，可切换为“校内兼容模式”直接走学校 DHCP DNS（同时保留埋点屏蔽、AAAA 过滤与游戏分流）。'));
		o.value('doh', _('DoH 隐私分流模式（公网走 DoH，校园域名直连校内 DNS）'));
		o.value('campus_dhcp', _('校内兼容模式（全部解析直连学校 DHCP DNS，冷门内网全兼容）'));
		o.default = 'doh';

		o = s.taboption('protocol', form.Flag, 'dns_campus_passthrough', _('放行学校 DHCP 下发 DNS 解析校园/认证域名'),
			_('自动读取 WAN 口 DHCP 下发的校内 DNS 与 Option 15 搜索域，将 *.edu.cn 及常见校园认证域名直连校内 DNS 解析，防止开启 DoH 后无法访问校园网认证页或内网系统。'));
		o.rmempty = false;
		o.depends('dns_upstream_mode', 'doh');

		o = s.taboption('protocol', form.DynamicList, 'custom_campus_domains', _('自定义走学校 DHCP DNS 的域名'),
			_('若学校认证页或内网不是 .edu.cn 域名，可在此添加（如 nnlgxy.cn），自动转发至 WAN DHCP 下发的校内 DNS。'));
		o.placeholder = 'nnlgxy.cn';
		o.depends({ dns_upstream_mode: 'doh', dns_campus_passthrough: '1' });

		o = s.taboption('protocol', form.Flag, 'ntp_hijack', _('劫持局域网 UDP/123 NTP 同步到本机'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'block_quic', _('阻断 QUIC (UDP/443) 防特征绕行'),
			_('默认关闭。开启可能影响手游内资源热更/下载（如腾讯 GCloud/Puffer 等走 UDP/443 的下载器）。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'ipv6_guard', _('阻断 LAN IPv6 转发防多终端泄漏'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'ipv6_nat66', _('教育网原生 IPv6 单终端 NAT66 伪装'),
			_('关闭“阻断 LAN IPv6”后可选开启：将全宿舍 IPv6 流量统一伪装为路由器单终端 IPv6 地址出站，并自动统一 IPv6 Hop Limit (128/64)、归零 IPv6 DSCP 及放行 AAAA 解析。'));
		o.rmempty = false;
		o.depends('ipv6_guard', '0');

		o = s.taboption('protocol', form.Flag, 'block_stun', _('阻断 WebRTC STUN (UDP 3478/5349/19302) 防内网穿透探测'),
			_('防止网页或客户端通过 STUN 探测并上报局域网多私有 IP 与 NAT 端口映射拓扑。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'block_pcdn', _('屏蔽后台 PCDN / P2P 偷跑上传域名'),
			_('默认开启。拦截常见视频/直播客户端后台 PCDN 节点域名，防止产生数千条高并发 UDP 上传触发校园网异常流量封号。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'icmp_drop_low_ttl', _('严格模式：丢弃 LAN 低 TTL (TTL<70) Ping 包'),
			_('默认关闭。单端伪装 Windows PC 时开启，可阻止手机/Linux 终端的 ICMP Ping 暴露原始低 TTL 特征。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.Flag, 'dpi_split', _('启用智能业务域名分流（nftset）'),
			_('主流游戏平台与热更 CDN（腾讯/Steam/Riot/Epic/暴雪/EA/育碧/主机/米哈游/网易/B站等）直通绕过用户态 UA 改写并优先卸载（保留 L3 防检测）；双终端模式下按 Windows/手机系统域名防串线；阻断高危探测 UDP。'));
		o.rmempty = false;

		o = s.taboption('protocol', form.DynamicList, 'custom_game_domains', _('自定义游戏 / 下载直通域名'),
			_('填入需要绕过用户态 HTTP UA 改写的游戏热更或下载域名（如 down.example.com），解析出的 IP 自动写入 @game_cdn_ips。'));
		o.placeholder = 'down.example.com';
		o.depends('dpi_split', '1');

		o = s.taboption('protocol', form.DynamicList, 'custom_drop_udp_domains', _('自定义高危探测 UDP 阻断域名'),
			_('填入需要丢弃出站 UDP 的埋点/探测域名，解析出的 IP 自动写入 @dpi_drop_udp_ips。'));
		o.placeholder = 'probe.example.com';
		o.depends('dpi_split', '1');

		o = s.taboption('dhcp', form.ListValue, 'dhcp_fingerprint', _('主 WAN DHCP 客户端指纹'));
		o.value('windows', _('Windows PC (MSFT 5.0 + Win Option 55)'));
		o.value('android', _('Android 手机 (android-dhcp-16 + Android Option 55)'));
		o.value('none', _('关闭伪装（系统默认）'));

		o = s.taboption('dhcp', form.Value, 'pc_hostname', _('Windows 主机名（Option 12）'));
		o = s.taboption('dhcp', form.Value, 'mb_hostname', _('Android 主机名（Option 12）'));

		s = m.section(form.NamedSection, 'dual', 'dual', _('双终端分流配置（仅 dual_split 模式生效）'));
		o = s.option(form.ListValue, 'topology', _('副 WAN 拓扑适配'));
		o.value('auto', _('自动识别（优先无线 STA/wwan → 独立双网卡 → ARM 单口 macvlan）'));
		o.value('wifi_sta', _('校园 Wi-Fi 无线中继 (wwan / trm_wwan，推荐有线+校园Wi-Fi)'));
		o.value('dual_nic', _('独立双网卡（推荐用于双墙口 / PVE / ESXi / VMware / KVM）'));
		o.value('macvlan', _('单 WAN 口 macvlan 虚拟子口（推荐用于单墙口 ARM 硬路由）'));

		o = s.option(form.ListValue, 'failover_policy', _('副 WAN 断线策略'));
		o.value('fallback', _('兜底走主口（Wi-Fi 临时断线时不断网）'));
		o.value('strict', _('严格防串指纹（Wi-Fi 断线时手机不走有线主口）'));

		o = s.option(form.Value, 'wan_pc_iface', _('PC 主出口逻辑接口'));
		o.default = 'wan';

		o = s.option(form.Value, 'wan_mb_iface', _('移动副出口逻辑接口（有线+校园Wi-Fi 可填 wwan 或 trm_wwan）'));
		o.default = 'wan_mb';

		o = s.option(form.Value, 'wan_mb_device', _('副出口物理/虚拟网卡名（留空自动探测）'));
		o = s.option(form.Value, 'wan_mb_mac', _('副出口固定 MAC（留空自动生成）'));

		o = s.option(form.Value, 'pc_ttl_threshold', _('TTL 分类阈值（<= 此值归入移动通道）'));
		o.datatype = 'range(1,128)';
		o.default = '64';

		o = s.option(form.Flag, 'dhcp_classify', _('启用 LAN DHCP 指纹精准分类'),
			_('通过 dnsmasq Option 60 与主机名自动识别 Windows / macOS / Linux 电脑与手机，避免 macOS/Linux (TTL=64) 被误分流到手机通道。'));
		o.rmempty = false;

		s = m.section(form.NamedSection, 'portal', 'portal', _('校园网网页认证保活'));
		o = s.option(form.Flag, 'enabled', _('启用断网检测与自动重登'));
		o.rmempty = false;
		o = s.option(form.Value, 'check_url', _('连通性探测 URL'));
		o.default = 'http://connect.rom.miui.com/generate_204';
		o = s.option(form.Value, 'check_interval', _('检测间隔（秒）'));
		o.datatype = 'range(10,3600)';
		o.default = '60';
		o = s.option(form.Value, 'login_url', _('登录接口 URL'));
		o = s.option(form.ListValue, 'login_method', _('请求方法'));
		o.value('GET', 'GET');
		o.value('POST', 'POST');
		o = s.option(form.Value, 'login_data', _('POST 表单数据'));
		o = s.option(form.Value, 'custom_script', _('自定义认证脚本路径（可选）'));

		return m.render();
	}
});
