'use strict';
'require view';
'require rpc';
'require poll';

var callTelemetry = rpc.declare({
	object: 'luci.campusguard.stats',
	method: 'get',
	expect: {}
});

function fmtNum(n) {
	n = Number(n) || 0;
	if (n >= 1e9) return (n / 1e9).toFixed(2) + 'B';
	if (n >= 1e6) return (n / 1e6).toFixed(2) + 'M';
	if (n >= 1e4) return (n / 1e3).toFixed(1) + 'K';
	return Math.round(n).toLocaleString();
}

function fmtBytes(b) {
	b = Number(b) || 0;
	if (b >= 1099511627776) return (b / 1099511627776).toFixed(2) + ' TB';
	if (b >= 1073741824) return (b / 1073741824).toFixed(2) + ' GB';
	if (b >= 1048576) return (b / 1048576).toFixed(2) + ' MB';
	if (b >= 1024) return (b / 1024).toFixed(1) + ' KB';
	return Math.round(b) + ' B';
}

function fmtRate(v, unit) {
	v = Number(v) || 0;
	if (v < 0) v = 0;
	if (v >= 1000) return (v / 1000).toFixed(1) + 'k ' + unit;
	if (v >= 10) return Math.round(v) + ' ' + unit;
	return v.toFixed(1) + ' ' + unit;
}

function fmtDuration(sec) {
	sec = Math.max(0, Math.floor(Number(sec) || 0));
	var d = Math.floor(sec / 86400);
	var h = Math.floor((sec % 86400) / 3600);
	var m = Math.floor((sec % 3600) / 60);
	var s = sec % 60;
	if (d > 0) return d + 'd ' + h + 'h ' + m + 'm';
	if (h > 0) return h + 'h ' + m + 'm ' + s + 's';
	if (m > 0) return m + 'm ' + s + 's';
	return s + 's';
}

function fmtAgo(ts, now) {
	if (!ts) return '-';
	var diff = Math.max(0, Math.floor((now || Math.floor(Date.now() / 1000)) - ts));
	if (diff < 5) return '刚刚';
	if (diff < 60) return diff + '秒前';
	if (diff < 3600) return Math.floor(diff / 60) + '分钟前';
	return Math.floor(diff / 3600) + '小时前';
}

function buildSvgPoints(series, maxVal, width, height, pad) {
	var len = series.length;
	if (len === 0) return '';
	var usableW = width - pad * 2;
	var usableH = height - pad * 2;
	var denom = maxVal > 0 ? maxVal : 1;
	var step = len > 1 ? usableW / (len - 1) : 0;
	var pts = new Array(len);
	for (var i = 0; i < len; i++) {
		var x = pad + i * step;
		var y = pad + usableH - (Math.min(series[i], denom) / denom) * usableH;
		pts[i] = x.toFixed(1) + ',' + y.toFixed(1);
	}
	return pts.join(' ');
}

function buildAreaPoints(linePts, width, height, pad) {
	if (!linePts) return '';
	var parts = linePts.split(' ');
	var firstX = parts[0].split(',')[0];
	var lastX = parts[parts.length - 1].split(',')[0];
	var bottomY = (height - pad).toFixed(1);
	return firstX + ',' + bottomY + ' ' + linePts + ' ' + lastX + ',' + bottomY;
}

function createSvgEl(tag, attrs) {
	var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
	if (attrs) {
		for (var k in attrs)
			el.setAttribute(k, attrs[k]);
	}
	return el;
}

return view.extend({
	_paused: false,
	_interval: 2,
	_baseline: null,
	_prev: null,
	_prevMs: 0,
	_histMax: 60,
	_hist: null,
	_filter: '',
	_lastSampleSig: '',
	_lastSamples: [],
	_lastNow: 0,
	_els: null,
	_pollFn: null,

	load: function() {
		var t0 = performance.now();
		return callTelemetry().then(function(data) {
			return { data: data || {}, rtt: performance.now() - t0 };
		}).catch(function() {
			return { data: {}, rtt: 0 };
		});
	},

	_extractFlat: function(d) {
		var u = d.uarf || {};
		var nfq = u.nfq || {};
		var ebpf = u.ebpf || {};
		var tot = u.totals || {};
		var nc = (d.nft && d.nft.counters) || {};
		var c = function(k) { return (nc[k] && nc[k].p) ? Number(nc[k].p) : 0; };
		var cb = function(k) { return (nc[k] && nc[k].b) ? Number(nc[k].b) : 0; };

		var blocks = c('cg_httpdns') + c('cg_quic') + c('cg_stun') + c('cg_dpi_udp') +
			c('cg_dns_tcp') + c('cg_ipv6') + c('cg_icmp') + c('cg_ban') + (Number(tot.quic_blocked) || 0);

		return {
			ua_rewritten: Number(tot.ua_rewritten) || 0,
			ua_nfq: Number(nfq.ua_rewritten) || 0,
			ua_ebpf: Number(ebpf.ua_rewritten) || 0,
			ipid_zeroed: Number(tot.ipid_zeroed) || 0,
			ttl_pkts: c('cg_ttl') + (Number(tot.ttl_rewritten) || 0),
			ttl_bytes: cb('cg_ttl'),
			dscp_pkts: c('cg_dscp'),
			dscp_bytes: cb('cg_dscp'),
			tcpts_cleared: Number(tot.tcp_ts_cleared) || 0,
			tcpwin_norm: Number(tot.tcp_win_rewritten) || 0,
			ebpf_pkts: Number(ebpf.packets_seen) || 0,
			ebpf_nft_pkts: c('cg_ebpf_fast') + c('cg_ebpf_ua'),
			nfq_pkts: Number(nfq.packets_seen) || 0,
			game_cdn_pkts: c('cg_game_cdn'),
			game_cdn_bytes: cb('cg_game_cdn'),
			live_cdn_pkts: c('cg_live_cdn'),
			live_cdn_bytes: cb('cg_live_cdn'),
			enc_bypass_pkts: c('cg_enc_bypass'),
			enc_bypass_bytes: cb('cg_enc_bypass'),
			non_http_pkts: c('cg_non_http'),
			non_http_bytes: cb('cg_non_http'),
			flow_offload_pkts: c('cg_flow_offload'),
			flow_offload_bytes: cb('cg_flow_offload'),
			blocks_total: blocks,
			httpdns_pkts: c('cg_httpdns'),
			httpdns_bytes: cb('cg_httpdns'),
			quic_pkts: c('cg_quic') + (Number(tot.quic_blocked) || 0),
			stun_pkts: c('cg_stun'),
			dpi_udp_pkts: c('cg_dpi_udp'),
			dns_tcp_pkts: c('cg_dns_tcp'),
			ipv6_pkts: c('cg_ipv6'),
			icmp_pkts: c('cg_icmp'),
			ban_pkts: c('cg_ban'),
			nfq_pc_pkts: c('cg_nfq_pc'),
			nfq_pc_bytes: cb('cg_nfq_pc'),
			nfq_mb_pkts: c('cg_nfq_mb'),
			nfq_mb_bytes: cb('cg_nfq_mb'),
			desync_reordered: Number(nfq.desync_reordered) || 0,
			desync_injected: Number(nfq.desync_injected) || 0,
			l0_empty: Number(nfq.l0_empty) || 0,
			l1_hits: Number(nfq.l1_hits) || 0,
			not_http: Number(nfq.not_http) || 0,
			keepalive: Number(nfq.keepalive) || 0,
			close_offload: Number(nfq.close_offload) || 0,
			ct_destroyed: Number(nfq.ct_destroyed) || 0,
			ebpf_fallback: Number(ebpf.fallback_to_nfq) || 0
		};
	},

	_rel: function(flat, key) {
		var v = flat[key] || 0;
		if (!this._baseline) return v;
		var b = this._baseline[key] || 0;
		return v >= b ? (v - b) : v;
	},

	_injectStyles: function() {
		if (document.getElementById('cg-stats-css')) return;
		var st = document.createElement('style');
		st.id = 'cg-stats-css';
		st.textContent = [
			'.cg-wrap{--cg-bd:rgba(128,128,128,.2);--cg-bg:rgba(128,128,128,.05);--cg-sub:rgba(128,128,128,.8);font-variant-numeric:tabular-nums;}',
			'.cg-topbar{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px;padding:12px 14px;border:1px solid var(--cg-bd);border-radius:10px;background:var(--cg-bg);margin-bottom:14px;}',
			'.cg-badges{display:flex;flex-wrap:wrap;align-items:center;gap:8px;}',
			'.cg-pill{display:inline-flex;align-items:center;gap:6px;padding:3px 10px;border-radius:999px;font-size:12px;font-weight:600;border:1px solid var(--cg-bd);background:var(--cg-bg);}',
			'.cg-pill.ok{color:#10b981;border-color:rgba(16,185,129,.35);background:rgba(16,185,129,.1);}',
			'.cg-pill.warn{color:#f59e0b;border-color:rgba(245,158,11,.35);background:rgba(245,158,11,.1);}',
			'.cg-pill.info{color:#3b82f6;border-color:rgba(59,130,246,.35);background:rgba(59,130,246,.1);}',
			'.cg-dot{width:8px;height:8px;border-radius:50%;background:currentColor;display:inline-block;}',
			'.cg-ctrls{display:flex;flex-wrap:wrap;align-items:center;gap:6px;}',
			'.cg-ctrls select,.cg-ctrls button{height:30px;padding:0 10px;font-size:12px;border-radius:6px;cursor:pointer;}',
			'.cg-kpi-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:12px;margin-bottom:14px;}',
			'.cg-card{padding:14px;border:1px solid var(--cg-bd);border-radius:10px;background:var(--cg-bg);position:relative;overflow:hidden;}',
			'.cg-card-top{display:flex;justify-content:space-between;align-items:center;font-size:12px;opacity:.78;margin-bottom:6px;}',
			'.cg-card-val{font-size:26px;font-weight:700;line-height:1.15;letter-spacing:-0.5px;}',
			'.cg-card-sub{font-size:11.5px;opacity:.72;margin-top:6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}',
			'.cg-rate{font-size:11px;font-weight:600;padding:1px 7px;border-radius:999px;background:rgba(59,130,246,.12);color:#3b82f6;}',
			'.cg-bar-box{padding:14px;border:1px solid var(--cg-bd);border-radius:10px;background:var(--cg-bg);margin-bottom:14px;}',
			'.cg-stack{display:flex;height:14px;border-radius:8px;overflow:hidden;background:rgba(128,128,128,.16);margin:10px 0 8px;}',
			'.cg-seg{height:100%;transition:width .35s ease;}',
			'.cg-legend{display:flex;flex-wrap:wrap;gap:14px;font-size:12px;}',
			'.cg-leg-item{display:inline-flex;align-items:center;gap:6px;}',
			'.cg-sw{width:10px;height:10px;border-radius:3px;display:inline-block;}',
			'.cg-charts{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:12px;margin-bottom:14px;}',
			'.cg-chart-card{padding:14px;border:1px solid var(--cg-bd);border-radius:10px;background:var(--cg-bg);}',
			'.cg-chart-hdr{display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;font-size:13px;font-weight:600;}',
			'.cg-svg{width:100%;height:110px;display:block;}',
			'.cg-panel{padding:14px;border:1px solid var(--cg-bd);border-radius:10px;background:var(--cg-bg);margin-bottom:14px;}',
			'.cg-panel-hdr{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:8px;margin-bottom:10px;}',
			'.cg-panel-title{font-size:14px;font-weight:700;}',
			'.cg-search{height:28px;padding:0 10px;font-size:12px;border-radius:6px;border:1px solid var(--cg-bd);min-width:200px;}',
			'.cg-ua-target{font-size:11.5px;opacity:.75;margin-bottom:8px;font-family:monospace;word-break:break-all;}',
			'.cg-tbl{width:100%;border-collapse:collapse;font-size:12.5px;}',
			'.cg-tbl th,.cg-tbl td{padding:7px 8px;border-bottom:1px solid var(--cg-bd);text-align:left;vertical-align:middle;}',
			'.cg-tbl th{font-size:11.5px;opacity:.72;font-weight:600;}',
			'.cg-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;word-break:break-all;}',
			'.cg-tag{display:inline-block;padding:1px 6px;border-radius:4px;font-size:11px;font-weight:600;}',
			'.cg-tag.pc{background:rgba(59,130,246,.15);color:#3b82f6;}',
			'.cg-tag.mb{background:rgba(168,85,247,.15);color:#a855f7;}',
			'.cg-two-col{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:12px;margin-bottom:14px;}',
			'.cg-dual-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px;margin-bottom:14px;}',
			'.cg-empty{padding:18px;text-align:center;opacity:.65;font-size:12.5px;}'
		].join('\n');
		document.head.appendChild(st);
	},

	_makeKpiCard: function(id, title, color) {
		var valEl = E('div', { 'class': 'cg-card-val', 'style': 'color:' + color }, '0');
		var rateEl = E('span', { 'class': 'cg-rate' }, '0 /s');
		var subEl = E('div', { 'class': 'cg-card-sub' }, '-');
		this._els['kpi_' + id + '_val'] = valEl;
		this._els['kpi_' + id + '_rate'] = rateEl;
		this._els['kpi_' + id + '_sub'] = subEl;
		return E('div', { 'class': 'cg-card' }, [
			E('div', { 'class': 'cg-card-top' }, [E('span', {}, title), rateEl]),
			valEl,
			subEl
		]);
	},

	_makeChartCard: function(id, title, leg1, col1, leg2, col2) {
		var svg = createSvgEl('svg', { 'class': 'cg-svg', 'viewBox': '0 0 400 110', 'preserveAspectRatio': 'none' });
		for (var g = 1; g <= 3; g++) {
			var gy = (g * 27.5).toFixed(1);
			svg.appendChild(createSvgEl('line', {
				x1: '0', y1: gy, x2: '400', y2: gy,
				stroke: 'rgba(128,128,128,0.16)', 'stroke-width': '1', 'stroke-dasharray': '3,3'
			}));
		}
		var area1 = createSvgEl('polygon', { fill: col1, 'fill-opacity': '0.14', points: '' });
		var line1 = createSvgEl('polyline', { fill: 'none', stroke: col1, 'stroke-width': '2', 'stroke-linejoin': 'round', points: '' });
		var area2 = createSvgEl('polygon', { fill: col2, 'fill-opacity': '0.12', points: '' });
		var line2 = createSvgEl('polyline', { fill: 'none', stroke: col2, 'stroke-width': '2', 'stroke-linejoin': 'round', points: '' });
		svg.appendChild(area1);
		svg.appendChild(area2);
		svg.appendChild(line1);
		svg.appendChild(line2);

		var peakEl = E('span', { 'style': 'font-size:11.5px;opacity:.7;font-weight:500;' }, '峰值: 0');
		this._els['ch_' + id + '_a1'] = area1;
		this._els['ch_' + id + '_l1'] = line1;
		this._els['ch_' + id + '_a2'] = area2;
		this._els['ch_' + id + '_l2'] = line2;
		this._els['ch_' + id + '_peak'] = peakEl;

		return E('div', { 'class': 'cg-chart-card' }, [
			E('div', { 'class': 'cg-chart-hdr' }, [E('span', {}, title), peakEl]),
			svg,
			E('div', { 'class': 'cg-legend', 'style': 'margin-top:6px;' }, [
				E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:' + col1 }), leg1]),
				E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:' + col2 }), leg2])
			])
		]);
	},

	_makeRow: function(prefix, key, label) {
		var v1 = E('td', { 'class': 'cg-mono', 'style': 'text-align:right;font-weight:600;' }, '0');
		var v2 = E('td', { 'class': 'cg-mono', 'style': 'text-align:right;opacity:.75;' }, '-');
		this._els[prefix + '_' + key + '_1'] = v1;
		this._els[prefix + '_' + key + '_2'] = v2;
		return E('tr', {}, [E('td', {}, label), v1, v2]);
	},

	_renderUaTable: function(samples, now) {
		var tbody = this._els.ua_tbody;
		var q = (this._filter || '').toLowerCase();
		var filtered = [];
		for (var i = 0; i < samples.length; i++) {
			var s = samples[i];
			if (q) {
				var hay = ((s.ip || '') + ' ' + (s.host || '') + ' ' + (s.ua || '')).toLowerCase();
				if (hay.indexOf(q) === -1) continue;
			}
			filtered.push(s);
		}
		this._els.ua_count.textContent = filtered.length + ' / ' + samples.length + ' 条特征';
		if (filtered.length === 0) {
			tbody.innerHTML = '';
			tbody.appendChild(E('tr', {}, [
				E('td', { 'colspan': '5', 'class': 'cg-empty' },
					samples.length === 0
						? '尚未捕获到明文 HTTP User-Agent 改写样本（HTTPS/游戏加密流量已免排队放行；访问任意明文 HTTP 请求后将实时出现在此）'
						: '没有匹配筛选条件的 User-Agent 记录')
			]));
			return;
		}
		var frag = document.createDocumentFragment();
		for (var j = 0; j < filtered.length; j++) {
			var it = filtered[j];
			var dev = it.host ? (it.host + ' (' + it.ip + ')') : it.ip;
			var roleCls = it.role === 'MB' ? 'cg-tag mb' : 'cg-tag pc';
			frag.appendChild(E('tr', {}, [
				E('td', { 'class': 'cg-mono', 'style': 'white-space:nowrap;' }, dev),
				E('td', {}, E('span', { 'class': roleCls }, it.role || 'PC')),
				E('td', { 'class': 'cg-mono' }, it.ua),
				E('td', { 'class': 'cg-mono', 'style': 'text-align:right;font-weight:700;color:#10b981;' }, fmtNum(it.hits)),
				E('td', { 'style': 'white-space:nowrap;opacity:.75;text-align:right;' }, fmtAgo(it.last_seen, now))
			]));
		}
		tbody.innerHTML = '';
		tbody.appendChild(frag);
	},

	_updateUI: function(d, rtt) {
		if (!d || !this._els) return;
		this._lastRaw = d;
		var els = this._els;
		var flat = this._extractFlat(d);
		var nowMs = performance.now();
		var dt = this._prevMs > 0 ? Math.max(0.2, (nowMs - this._prevMs) / 1000) : 0;

		var rEbpf = 0, rNfq = 0, rUa = 0, rIpid = 0, rTtl = 0, rTcp = 0, rBlk = 0, rFast = 0;
		if (this._prev && dt > 0) {
			var diff = function(a, b) { return a >= b ? (a - b) / dt : 0; };
			rEbpf = diff(flat.ebpf_pkts, this._prev.ebpf_pkts);
			rNfq = diff(flat.nfq_pkts, this._prev.nfq_pkts);
			rUa = diff(flat.ua_rewritten, this._prev.ua_rewritten);
			rIpid = diff(flat.ipid_zeroed, this._prev.ipid_zeroed);
			rTtl = diff(flat.ttl_pkts, this._prev.ttl_pkts);
			rTcp = diff(flat.tcpts_cleared + flat.tcpwin_norm, this._prev.tcpts_cleared + this._prev.tcpwin_norm);
			rBlk = diff(flat.blocks_total, this._prev.blocks_total);
			rFast = diff(
				flat.ebpf_pkts + flat.game_cdn_pkts + flat.enc_bypass_pkts + flat.non_http_pkts,
				this._prev.ebpf_pkts + this._prev.game_cdn_pkts + this._prev.enc_bypass_pkts + this._prev.non_http_pkts
			);
		}
		this._prev = flat;
		this._prevMs = nowMs;

		var u = d.uarf || {};
		var sys = d.system || {};
		var ebpfOn = !!(u.ebpf && u.ebpf.attached);

		// Top bar status badges
		if (d.enabled && u.running) {
			els.status_pill.className = 'cg-pill ok';
			els.status_txt.textContent = ebpfOn ? '运行中 · eBPF TCX + NFQUEUE' : '运行中 · NFQUEUE 模式';
		} else if (d.enabled) {
			els.status_pill.className = 'cg-pill warn';
			els.status_txt.textContent = '等待引擎上报';
		} else {
			els.status_pill.className = 'cg-pill warn';
			els.status_txt.textContent = '已停用';
		}

		var modeLabel = d.mode === 'dual_split' ? '双线分流 (PC+MB)' : (d.mode === 'single_mb' ? '单终端 · 手机' : '单终端 · PC');
		els.mode_pill.textContent = modeLabel + ' · TTL ' + (d.ttl_target || 128);
		els.sys_pill.textContent = 'CPU ' + (sys.cpu_pct != null ? sys.cpu_pct.toFixed(1) : '0.0') + '% · 内存 ' +
			(sys.mem && sys.mem.total_kb ? Math.round((sys.mem.used_kb * 100) / sys.mem.total_kb) + '%' : '-') +
			' · 连接 ' + fmtNum(sys.conntrack_count) + '/' + fmtNum(sys.conntrack_max);
		els.rtt_pill.textContent = 'RPC ' + (rtt > 0 ? rtt.toFixed(1) : '<1') + ' ms · 运行 ' + fmtDuration(u.uptime_s || 0);

		// Relative counters (supports instant zero-cost baseline reset)
		var vUa = this._rel(flat, 'ua_rewritten');
		var vUaNfq = this._rel(flat, 'ua_nfq');
		var vUaEbpf = this._rel(flat, 'ua_ebpf');
		var vIpid = this._rel(flat, 'ipid_zeroed');
		var vTtl = this._rel(flat, 'ttl_pkts');
		var vTtlB = this._rel(flat, 'ttl_bytes');
		var vDscp = this._rel(flat, 'dscp_pkts');
		var vTs = this._rel(flat, 'tcpts_cleared');
		var vWin = this._rel(flat, 'tcpwin_norm');
		var vBlk = this._rel(flat, 'blocks_total');
		var vEbpf = this._rel(flat, 'ebpf_pkts');
		var vGame = this._rel(flat, 'game_cdn_pkts');
		var vEnc = this._rel(flat, 'enc_bypass_pkts');
		var vNonHttp = this._rel(flat, 'non_http_pkts');
		var vNfq = this._rel(flat, 'nfq_pkts');
		var vFastTotal = vEbpf + vGame + vEnc + vNonHttp;
		var vGrandTotal = vFastTotal + vNfq;
		var offloadPct = vGrandTotal > 0 ? ((vFastTotal * 100) / vGrandTotal) : 100;

		// KPI Cards
		els.kpi_ua_val.textContent = fmtNum(vUa);
		els.kpi_ua_rate.textContent = fmtRate(rUa, '次/s');
		els.kpi_ua_sub.textContent = 'NFQUEUE ' + fmtNum(vUaNfq) + ' · eBPF ' + fmtNum(vUaEbpf) + ' · 模式 ' + (u.ua_mode || '-');

		els.kpi_ipid_val.textContent = fmtNum(vIpid);
		els.kpi_ipid_rate.textContent = fmtRate(rIpid, 'pps');
		els.kpi_ipid_sub.textContent = 'eBPF TCX 内核处理 ' + fmtNum(vEbpf) + ' 包 (' + (u.ebpf && u.ebpf.iface ? u.ebpf.iface : 'off') + ')';

		els.kpi_ttl_val.textContent = fmtNum(vTtl);
		els.kpi_ttl_rate.textContent = fmtRate(rTtl, 'pps');
		els.kpi_ttl_sub.textContent = '已处理 ' + fmtBytes(vTtlB) + ' · DSCP 清零 ' + fmtNum(vDscp) + ' 包';

		els.kpi_tcp_val.textContent = fmtNum(vTs + vWin);
		els.kpi_tcp_rate.textContent = fmtRate(rTcp, 'pps');
		els.kpi_tcp_sub.textContent = 'TCP TS 剥离 ' + fmtNum(vTs) + ' · Window 归一化 ' + fmtNum(vWin);

		els.kpi_blk_val.textContent = fmtNum(vBlk);
		els.kpi_blk_rate.textContent = fmtRate(rBlk, 'pps');
		els.kpi_blk_sub.textContent = 'HttpDNS ' + fmtNum(this._rel(flat, 'httpdns_pkts')) +
			' · QUIC ' + fmtNum(this._rel(flat, 'quic_pkts')) +
			' · DPI-UDP ' + fmtNum(this._rel(flat, 'dpi_udp_pkts'));

		els.kpi_fast_val.textContent = offloadPct.toFixed(1) + '%';
		els.kpi_fast_rate.textContent = fmtRate(rFast, 'pps');
		els.kpi_fast_sub.textContent = '游戏白名单 ' + fmtNum(vGame) + ' · 加密免排队 ' + fmtNum(vEnc) + ' · NFQ ' + fmtNum(vNfq);

		// Stacked Offload Efficiency Bar
		var denom = vGrandTotal > 0 ? vGrandTotal : 1;
		var pEbpf = (vEbpf * 100 / denom);
		var pGame = (vGame * 100 / denom);
		var pEnc = (vEnc * 100 / denom);
		var pNon = (vNonHttp * 100 / denom);
		var pNfq = (vNfq * 100 / denom);
		els.seg_ebpf.style.width = pEbpf.toFixed(2) + '%';
		els.seg_game.style.width = pGame.toFixed(2) + '%';
		els.seg_enc.style.width = pEnc.toFixed(2) + '%';
		els.seg_non.style.width = pNon.toFixed(2) + '%';
		els.seg_nfq.style.width = pNfq.toFixed(2) + '%';
		els.leg_ebpf.textContent = 'eBPF 内核快路径 ' + pEbpf.toFixed(1) + '% (' + fmtNum(vEbpf) + ')';
		els.leg_game.textContent = '游戏/CDN 白名单 ' + pGame.toFixed(1) + '% (' + fmtNum(vGame) + ')';
		els.leg_enc.textContent = '443/游戏加密免排队 ' + pEnc.toFixed(1) + '% (' + fmtNum(vEnc) + ')';
		els.leg_non.textContent = '非HTTP直通 ' + pNon.toFixed(1) + '% (' + fmtNum(vNonHttp) + ')';
		els.leg_nfq.textContent = 'NFQUEUE 深度解析 ' + pNfq.toFixed(1) + '% (' + fmtNum(vNfq) + ')';

		// Sparkline History
		var h = this._hist;
		h.ebpf.push(rEbpf);
		h.nfq.push(rNfq);
		h.ua.push(rUa);
		h.blk.push(rBlk);
		if (h.ebpf.length > this._histMax) {
			h.ebpf.shift(); h.nfq.shift(); h.ua.shift(); h.blk.shift();
		}

		var maxPps = 10;
		for (var i = 0; i < h.ebpf.length; i++) {
			if (h.ebpf[i] > maxPps) maxPps = h.ebpf[i];
			if (h.nfq[i] > maxPps) maxPps = h.nfq[i];
		}
		var lp1 = buildSvgPoints(h.ebpf, maxPps, 400, 110, 4);
		var lp2 = buildSvgPoints(h.nfq, maxPps, 400, 110, 4);
		els.ch_pps_l1.setAttribute('points', lp1);
		els.ch_pps_a1.setAttribute('points', buildAreaPoints(lp1, 400, 110, 4));
		els.ch_pps_l2.setAttribute('points', lp2);
		els.ch_pps_a2.setAttribute('points', buildAreaPoints(lp2, 400, 110, 4));
		els.ch_pps_peak.textContent = '峰值: ' + fmtRate(maxPps, 'pps');

		var maxAct = 5;
		for (var j = 0; j < h.ua.length; j++) {
			if (h.ua[j] > maxAct) maxAct = h.ua[j];
			if (h.blk[j] > maxAct) maxAct = h.blk[j];
		}
		var la1 = buildSvgPoints(h.ua, maxAct, 400, 110, 4);
		var la2 = buildSvgPoints(h.blk, maxAct, 400, 110, 4);
		els.ch_act_l1.setAttribute('points', la1);
		els.ch_act_a1.setAttribute('points', buildAreaPoints(la1, 400, 110, 4));
		els.ch_act_l2.setAttribute('points', la2);
		els.ch_act_a2.setAttribute('points', buildAreaPoints(la2, 400, 110, 4));
		els.ch_act_peak.textContent = '峰值: ' + fmtRate(maxAct, '/s');

		// Target UA preview & Top-32 UA samples table (diff-guarded)
		var targetUa = d.mode === 'single_mb' ? (d.target_ua && d.target_ua.mb) : (d.target_ua && d.target_ua.pc);
		els.ua_target.textContent = '目标替换 UA: ' + (u.ua_mode === 'repeat-F' ? "等长 'F' 填充模式" : (targetUa || '-'));
		var samples = u.ua_samples || [];
		var sig = '';
		for (var sIdx = 0; sIdx < samples.length; sIdx++) {
			var sm = samples[sIdx];
			sig += (sm.ip || '') + '|' + (sm.hits || 0) + '|' + (sm.last_seen || 0) + ';';
		}
		this._lastSamples = samples;
		this._lastNow = d.ts || Math.floor(Date.now() / 1000);
		if (sig !== this._lastSampleSig) {
			this._lastSampleSig = sig;
			this._renderUaTable(samples, this._lastNow);
		}

		// UARF Engine Detail Matrix
		els.eng_sessions_1.textContent = fmtNum(u.active_sessions || 0);
		els.eng_sessions_2.textContent = '队列数 ' + (u.queues || 0);
		els.eng_l0_1.textContent = fmtNum(this._rel(flat, 'l0_empty'));
		els.eng_l0_2.textContent = 'L1 命中 ' + fmtNum(this._rel(flat, 'l1_hits'));
		els.eng_nothttp_1.textContent = fmtNum(this._rel(flat, 'not_http'));
		els.eng_nothttp_2.textContent = 'KeepAlive ' + fmtNum(this._rel(flat, 'keepalive'));
		els.eng_close_1.textContent = fmtNum(this._rel(flat, 'close_offload'));
		els.eng_close_2.textContent = '连接回收 ' + fmtNum(this._rel(flat, 'ct_destroyed'));
		els.eng_desync_1.textContent = fmtNum(this._rel(flat, 'desync_reordered'));
		els.eng_desync_2.textContent = '伪包注入 ' + fmtNum(this._rel(flat, 'desync_injected'));
		els.eng_fallback_1.textContent = fmtNum(this._rel(flat, 'ebpf_fallback'));
		els.eng_fallback_2.textContent = ebpfOn ? 'eBPF 在线' : '纯 NFQ';

		// nftables Kernel Detail Matrix
		var sets = (d.nft && d.nft.sets) || {};
		els.nft_game_1.textContent = fmtNum(vGame) + ' / ' + fmtNum(this._rel(flat, 'live_cdn_pkts'));
		els.nft_game_2.textContent = '游戏 ' + (sets.game_cdn_ips || 0) + ' IP · 直播护航 ' + (sets.live_cdn_ips || 0) + ' IP (' + fmtBytes(this._rel(flat, 'live_cdn_bytes')) + ')';
		els.nft_enc_1.textContent = fmtNum(vEnc);
		els.nft_enc_2.textContent = fmtBytes(this._rel(flat, 'enc_bypass_bytes'));
		els.nft_httpdns_1.textContent = fmtNum(this._rel(flat, 'httpdns_pkts'));
		els.nft_httpdns_2.textContent = fmtBytes(this._rel(flat, 'httpdns_bytes'));
		els.nft_quic_1.textContent = fmtNum(this._rel(flat, 'quic_pkts')) + ' / ' + fmtNum(this._rel(flat, 'stun_pkts'));
		els.nft_quic_2.textContent = 'DNS-TCP ' + fmtNum(this._rel(flat, 'dns_tcp_pkts'));
		els.nft_dpi_1.textContent = fmtNum(this._rel(flat, 'dpi_udp_pkts'));
		els.nft_dpi_2.textContent = 'IPv6 ' + fmtNum(this._rel(flat, 'ipv6_pkts')) + ' · ICMP ' + fmtNum(this._rel(flat, 'icmp_pkts'));
		els.nft_sets_1.textContent = 'PC ' + (sets.dhcp_pc_ips || 0) + ' / MB ' + (sets.dhcp_mb_ips || 0);
		els.nft_sets_2.textContent = '封禁 ' + (sets.banned_ips || 0) + ' · 卸载流 ' + fmtNum(this._rel(flat, 'flow_offload_pkts'));

		// Dual-WAN panel visibility & update
		if (d.mode === 'dual_split' && d.dual) {
			els.dual_box.style.display = '';
			var dpc = d.dual.pc || {};
			var dmb = d.dual.mb || {};
			els.dual_pc_val.textContent = 'UA 改写 ' + fmtNum(dpc.ua_rewritten || 0) + ' · 活跃会话 ' + fmtNum(dpc.active_sessions || 0);
			els.dual_pc_sub.textContent = 'eBPF ' + fmtNum(dpc.ebpf_packets || 0) + ' · NFQ ' + fmtNum(dpc.nfq_packets || 0) + ' · 出站 ' + fmtBytes(this._rel(flat, 'nfq_pc_bytes'));
			els.dual_mb_val.textContent = 'UA 改写 ' + fmtNum(dmb.ua_rewritten || 0) + ' · 活跃会话 ' + fmtNum(dmb.active_sessions || 0);
			els.dual_mb_sub.textContent = 'NFQ ' + fmtNum(dmb.nfq_packets || 0) + ' · 出站 ' + fmtBytes(this._rel(flat, 'nfq_mb_bytes'));
		} else {
			els.dual_box.style.display = 'none';
		}
	},

	_schedulePoll: function() {
		var self = this;
		if (this._pollFn)
			poll.remove(this._pollFn);
		this._pollFn = function() {
			if (self._paused || document.hidden)
				return Promise.resolve();
			var t0 = performance.now();
			return callTelemetry().then(function(data) {
				self._updateUI(data || {}, performance.now() - t0);
			}).catch(function() {});
		};
		poll.add(this._pollFn, this._interval);
	},

	render: function(initial) {
		var self = this;
		this._injectStyles();
		this._els = {};
		this._hist = { ebpf: [], nfq: [], ua: [], blk: [] };
		this._prev = null;
		this._prevMs = 0;

		// Top status bar + controls
		var statusDot = E('span', { 'class': 'cg-dot' });
		var statusTxt = E('span', {}, '加载中...');
		var statusPill = E('span', { 'class': 'cg-pill info' }, [statusDot, statusTxt]);
		var modePill = E('span', { 'class': 'cg-pill' }, '-');
		var sysPill = E('span', { 'class': 'cg-pill' }, '-');
		var rttPill = E('span', { 'class': 'cg-pill info' }, 'RPC - ms');

		var pauseBtn = E('button', {
			'class': 'cbi-button cbi-button-neutral',
			'click': function() {
				self._paused = !self._paused;
				pauseBtn.textContent = self._paused ? '继续刷新' : '暂停';
			}
		}, '暂停');

		var intSel = E('select', {
			'change': function(ev) {
				self._interval = Math.max(1, parseInt(ev.target.value, 10) || 2);
				self._schedulePoll();
			}
		}, [
			E('option', { 'value': '1' }, '1 秒刷新'),
			E('option', { 'value': '2', 'selected': 'selected' }, '2 秒刷新'),
			E('option', { 'value': '5' }, '5 秒刷新')
		]);

		var resetBtn = E('button', {
			'class': 'cbi-button cbi-button-action',
			'click': function() {
				if (self._baseline) {
					self._baseline = null;
					resetBtn.textContent = '归零计数 (不重启)';
				} else if (self._prev) {
					self._baseline = Object.assign({}, self._prev);
					self._hist = { ebpf: [], nfq: [], ua: [], blk: [] };
					resetBtn.textContent = '恢复累计值';
				}
				if (self._lastRaw)
					self._updateUI(self._lastRaw, 0);
			}
		}, '归零计数 (不重启)');

		this._els.status_pill = statusPill;
		this._els.status_txt = statusTxt;
		this._els.mode_pill = modePill;
		this._els.sys_pill = sysPill;
		this._els.rtt_pill = rttPill;

		// Stacked offload efficiency bar
		var segEbpf = E('div', { 'class': 'cg-seg', 'style': 'background:#10b981;width:0%' });
		var segGame = E('div', { 'class': 'cg-seg', 'style': 'background:#3b82f6;width:0%' });
		var segEnc = E('div', { 'class': 'cg-seg', 'style': 'background:#8b5cf6;width:0%' });
		var segNon = E('div', { 'class': 'cg-seg', 'style': 'background:#06b6d4;width:0%' });
		var segNfq = E('div', { 'class': 'cg-seg', 'style': 'background:#f59e0b;width:0%' });
		var legEbpf = E('span', {}, 'eBPF 内核快路径 0%');
		var legGame = E('span', {}, '游戏/CDN 白名单 0%');
		var legEnc = E('span', {}, '443/游戏加密免排队 0%');
		var legNon = E('span', {}, '非HTTP直通 0%');
		var legNfq = E('span', {}, 'NFQUEUE 深度解析 0%');
		this._els.seg_ebpf = segEbpf;
		this._els.seg_game = segGame;
		this._els.seg_enc = segEnc;
		this._els.seg_non = segNon;
		this._els.seg_nfq = segNfq;
		this._els.leg_ebpf = legEbpf;
		this._els.leg_game = legGame;
		this._els.leg_enc = legEnc;
		this._els.leg_non = legNon;
		this._els.leg_nfq = legNfq;

		// Top-32 Rewritten User-Agent table
		var uaCount = E('span', { 'class': 'cg-pill' }, '0 条特征');
		var uaTarget = E('div', { 'class': 'cg-ua-target' }, '目标替换 UA: -');
		var uaTbody = E('tbody', {});
		var searchInput = E('input', {
			'class': 'cg-search',
			'type': 'text',
			'placeholder': '搜索设备名 / IP / 原始 UA...',
			'input': function(ev) {
				self._filter = ev.target.value || '';
				self._renderUaTable(self._lastSamples || [], self._lastNow);
			}
		});
		this._els.ua_count = uaCount;
		this._els.ua_target = uaTarget;
		this._els.ua_tbody = uaTbody;

		// Dual-WAN summary panel
		var dualPcVal = E('div', { 'style': 'font-size:16px;font-weight:700;margin:4px 0;' }, '-');
		var dualPcSub = E('div', { 'style': 'font-size:12px;opacity:.75;' }, '-');
		var dualMbVal = E('div', { 'style': 'font-size:16px;font-weight:700;margin:4px 0;' }, '-');
		var dualMbSub = E('div', { 'style': 'font-size:12px;opacity:.75;' }, '-');
		var dualBox = E('div', { 'class': 'cg-dual-grid', 'style': 'display:none;' }, [
			E('div', { 'class': 'cg-card' }, [
				E('div', { 'class': 'cg-card-top' }, [E('span', {}, 'PC 出口引擎 (uarf_pc)'), E('span', { 'class': 'cg-tag pc' }, 'WAN 1')]),
				dualPcVal, dualPcSub
			]),
			E('div', { 'class': 'cg-card' }, [
				E('div', { 'class': 'cg-card-top' }, [E('span', {}, '手机出口引擎 (uarf_mb)'), E('span', { 'class': 'cg-tag mb' }, 'WAN 2')]),
				dualMbVal, dualMbSub
			])
		]);
		this._els.dual_box = dualBox;
		this._els.dual_pc_val = dualPcVal;
		this._els.dual_pc_sub = dualPcSub;
		this._els.dual_mb_val = dualMbVal;
		this._els.dual_mb_sub = dualMbSub;

		var root = E('div', { 'class': 'cg-wrap' }, [
			E('div', { 'class': 'cg-topbar', 'style': 'padding:16px 18px;border-radius:12px;' }, [
				E('div', {}, [
					E('div', { 'style': 'font-size:18px;font-weight:700;margin-bottom:4px;' }, 'CampusGuard 实时数据看板'),
					E('div', { 'style': 'font-size:12.5px;opacity:.75;' }, '基于 eBPF TCX 每核无锁计数器、nftables 规则命中统计与 tmpfs 零闪存遥测的实时可视化监控。')
				]),
				E('div', { 'class': 'cg-ctrls' }, [
					E('a', { 'class': 'cbi-button cbi-button-neutral', 'href': L.url('admin', 'services', 'campusguard', 'overview'), 'style': 'display:inline-flex;align-items:center;text-decoration:none;' }, '← 策略配置'),
					intSel, pauseBtn, resetBtn
				])
			]),
			E('div', { 'class': 'cg-topbar', 'style': 'padding:10px 14px;' }, [
				E('div', { 'class': 'cg-badges' }, [statusPill, modePill, sysPill, rttPill])
			]),
			E('div', { 'class': 'cg-kpi-grid' }, [
				this._makeKpiCard('ua', 'User-Agent 已改写', '#10b981'),
				this._makeKpiCard('ipid', 'IPID 清零 (RFC 6864)', '#3b82f6'),
				this._makeKpiCard('ttl', 'TTL 归一化 & DSCP 清零', '#8b5cf6'),
				this._makeKpiCard('tcp', 'TCP TS 剥离 & Win 修正', '#06b6d4'),
				this._makeKpiCard('blk', '协议泄漏防护拦截', '#ef4444'),
				this._makeKpiCard('fast', '免排队内核直通率', '#f59e0b')
			]),
			E('div', { 'class': 'cg-bar-box' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;font-size:13px;font-weight:600;' }, [
					E('span', {}, '数据包分层卸载效率（零拷贝内核直通 vs 用户态深度解析）'),
					E('span', { 'style': 'font-size:11.5px;opacity:.7;font-weight:400;' }, 'eBPF + nftables 每核无锁计数器 · tmpfs 零闪存写入')
				]),
				E('div', { 'class': 'cg-stack' }, [segEbpf, segGame, segEnc, segNon, segNfq]),
				E('div', { 'class': 'cg-legend' }, [
					E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:#10b981' }), legEbpf]),
					E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:#3b82f6' }), legGame]),
					E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:#8b5cf6' }), legEnc]),
					E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:#06b6d4' }), legNon]),
					E('span', { 'class': 'cg-leg-item' }, [E('span', { 'class': 'cg-sw', 'style': 'background:#f59e0b' }), legNfq])
				])
			]),
			dualBox,
			E('div', { 'class': 'cg-charts' }, [
				this._makeChartCard('pps', '实时吞吐速率 (pps)', 'eBPF 内核快路径', '#10b981', 'NFQUEUE 用户态', '#f59e0b'),
				this._makeChartCard('act', '实时改写与防护速率 (/s)', 'UA 改写速率', '#3b82f6', '协议/HttpDNS/DPI 拦截', '#ef4444')
			]),
			E('div', { 'class': 'cg-panel' }, [
				E('div', { 'class': 'cg-panel-hdr' }, [
					E('div', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
						E('span', { 'class': 'cg-panel-title' }, '已捕获并改写的原始 User-Agent 实时榜单 (Top 32)'),
						uaCount
					]),
					searchInput
				]),
				uaTarget,
				E('div', { 'style': 'overflow-x:auto;' }, [
					E('table', { 'class': 'cg-tbl' }, [
						E('thead', {}, E('tr', {}, [
							E('th', {}, '内网终端'),
							E('th', {}, '角色'),
							E('th', {}, '捕获的原始 User-Agent（已原地改写）'),
							E('th', { 'style': 'text-align:right;' }, '命中次数'),
							E('th', { 'style': 'text-align:right;' }, '最近触发')
						])),
						uaTbody
					])
				])
			]),
			E('div', { 'class': 'cg-two-col' }, [
				E('div', { 'class': 'cg-panel', 'style': 'margin-bottom:0;' }, [
					E('div', { 'class': 'cg-panel-title', 'style': 'margin-bottom:8px;' }, 'UARF Rust + eBPF 引擎明细'),
					E('table', { 'class': 'cg-tbl' }, [
						E('thead', {}, E('tr', {}, [E('th', {}, '指标'), E('th', { 'style': 'text-align:right;' }, '主计数'), E('th', { 'style': 'text-align:right;' }, '关联指标')])),
						E('tbody', {}, [
							this._makeRow('eng', 'sessions', '活跃 HTTP DFA 会话'),
							this._makeRow('eng', 'l0', 'L0 空负载快速放行'),
							this._makeRow('eng', 'nothttp', '标定非 HTTP 流 (ct=43)'),
							this._makeRow('eng', 'close', 'Close 卸载 (ct=45)'),
							this._makeRow('eng', 'desync', 'DPI Desync 首包乱序'),
							this._makeRow('eng', 'fallback', 'eBPF 回退 NFQUEUE')
						])
					])
				]),
				E('div', { 'class': 'cg-panel', 'style': 'margin-bottom:0;' }, [
					E('div', { 'class': 'cg-panel-title', 'style': 'margin-bottom:8px;' }, 'nftables 内核防护与集合明细'),
					E('table', { 'class': 'cg-tbl' }, [
						E('thead', {}, E('tr', {}, [E('th', {}, '规则 / 集合'), E('th', { 'style': 'text-align:right;' }, '包数 / 规模'), E('th', { 'style': 'text-align:right;' }, '流量 / 附加')])),
						E('tbody', {}, [
							this._makeRow('nft', 'game', '游戏免排队 / 直播护航'),
							this._makeRow('nft', 'enc', '443/无畏契约免排队'),
							this._makeRow('nft', 'httpdns', 'HttpDNS / 公网 DoH 拦截'),
							this._makeRow('nft', 'quic', 'QUIC / WebRTC STUN 拦截'),
							this._makeRow('nft', 'dpi', '高危 UDP DPI/PCDN 拦截'),
							this._makeRow('nft', 'sets', '终端自动识别与流卸载')
						])
					])
				])
			])
		]);

		if (initial && initial.data)
			this._updateUI(initial.data, initial.rtt || 0);
		this._schedulePoll();
		return root;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
