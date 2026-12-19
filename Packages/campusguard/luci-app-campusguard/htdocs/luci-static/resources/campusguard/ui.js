'use strict';
'require baseclass';

var CSS = [
	'.cw-page{--cw-bd:rgba(128,128,128,.2);--cw-bg:rgba(128,128,128,.045);--cw-bg2:rgba(128,128,128,.085);--cw-mut:rgba(128,128,128,.82);--cw-r:12px;font-variant-numeric:tabular-nums;}',
	'.cw-hero{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:12px;padding:16px 18px;border:1px solid var(--cw-bd);border-radius:var(--cw-r);background:var(--cw-bg);margin-bottom:14px;}',
	'.cw-hero-title{font-size:18px;font-weight:700;margin:0 0 4px 0;line-height:1.25;}',
	'.cw-hero-desc{font-size:12.5px;opacity:.75;margin:0;line-height:1.45;max-width:760px;}',
	'.cw-hero-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center;}',
	'.cw-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:12px;margin-bottom:14px;}',
	'.cw-grid-2{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:12px;margin-bottom:14px;}',
	'.cw-card{padding:14px 16px;border:1px solid var(--cw-bd);border-radius:var(--cw-r);background:var(--cw-bg);}',
	'.cw-card-hd{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:10px;}',
	'.cw-card-title{font-size:13.5px;font-weight:700;margin:0;}',
	'.cw-kpi-label{font-size:12px;opacity:.74;margin-bottom:4px;display:flex;justify-content:space-between;align-items:center;}',
	'.cw-kpi-val{font-size:22px;font-weight:700;line-height:1.2;letter-spacing:-.3px;}',
	'.cw-kpi-sub{font-size:11.5px;opacity:.72;margin-top:6px;line-height:1.4;word-break:break-word;}',
	'.cw-pill{display:inline-flex;align-items:center;gap:6px;padding:3px 10px;border-radius:999px;font-size:12px;font-weight:600;border:1px solid var(--cw-bd);background:var(--cw-bg);white-space:nowrap;}',
	'.cw-pill.ok{color:#10b981;border-color:rgba(16,185,129,.35);background:rgba(16,185,129,.1);}',
	'.cw-pill.warn{color:#f59e0b;border-color:rgba(245,158,11,.35);background:rgba(245,158,11,.1);}',
	'.cw-pill.err{color:#ef4444;border-color:rgba(239,68,68,.35);background:rgba(239,68,68,.1);}',
	'.cw-pill.info{color:#3b82f6;border-color:rgba(59,130,246,.35);background:rgba(59,130,246,.1);}',
	'.cw-pill.purple{color:#8b5cf6;border-color:rgba(139,92,246,.35);background:rgba(139,92,246,.1);}',
	'.cw-pill.muted{opacity:.7;}',
	'.cw-dot{width:7px;height:7px;border-radius:50%;background:currentColor;display:inline-block;flex-shrink:0;}',
	'.cw-kv{width:100%;border-collapse:collapse;font-size:12.5px;}',
	'.cw-kv td{padding:7px 4px;border-bottom:1px solid var(--cw-bd);vertical-align:middle;}',
	'.cw-kv tr:last-child td{border-bottom:none;}',
	'.cw-kv td:first-child{opacity:.76;width:40%;white-space:nowrap;padding-right:10px;}',
	'.cw-kv td:last-child{text-align:right;font-weight:500;word-break:break-all;}',
	'.cw-tbl{width:100%;border-collapse:collapse;font-size:12.5px;}',
	'.cw-tbl th,.cw-tbl td{padding:9px 10px;border-bottom:1px solid var(--cw-bd);text-align:left;vertical-align:middle;}',
	'.cw-tbl th{font-size:11.5px;opacity:.72;font-weight:600;white-space:nowrap;}',
	'.cw-tbl tr:last-child td{border-bottom:none;}',
	'.cw-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;}',
	'.cw-btn-group{display:inline-flex;flex-wrap:wrap;gap:5px;align-items:center;}',
	'.cw-btn-xs{padding:3px 9px!important;font-size:11.5px!important;line-height:1.4!important;height:auto!important;border-radius:6px!important;}',
	'.cw-segbar{display:flex;flex-wrap:wrap;gap:6px;padding:6px;border:1px solid var(--cw-bd);border-radius:10px;background:var(--cw-bg);margin-bottom:14px;}',
	'.cw-segbtn{display:inline-flex;align-items:center;gap:6px;padding:6px 12px;border-radius:7px;border:1px solid transparent;background:transparent;font-size:12.5px;font-weight:600;cursor:pointer;color:inherit;opacity:.78;transition:all .15s ease;}',
	'.cw-segbtn:hover{opacity:1;background:var(--cw-bg2);}',
	'.cw-segbtn.active{opacity:1;background:rgba(59,130,246,.14);border-color:rgba(59,130,246,.38);color:#3b82f6;}',
	'.cw-term{background:#0f172a;color:#e2e8f0;padding:12px 14px;border-radius:10px;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;line-height:1.55;max-height:360px;overflow:auto;white-space:pre-wrap;word-break:break-word;margin:0;}',
	'.cw-note{padding:10px 14px;border-radius:8px;border:1px solid rgba(59,130,246,.28);background:rgba(59,130,246,.07);font-size:12px;line-height:1.5;margin-bottom:12px;}',
	'.cw-step-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:12px;margin-bottom:12px;}',
	'.cw-step{padding:12px 14px;border:1px solid var(--cw-bd);border-radius:10px;background:var(--cw-bg);}',
	'.cw-step-num{display:inline-flex;align-items:center;justify-content:center;width:22px;height:22px;border-radius:50%;background:#3b82f6;color:#fff;font-size:12px;font-weight:700;margin-right:8px;}',
	'.cw-step-hd{display:flex;align-items:center;font-size:13px;font-weight:700;margin-bottom:8px;}',
	'.cw-step select,.cw-step input{width:100%;box-sizing:border-box;margin-top:6px;}',
	'.cw-toolbar{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:10px;margin-bottom:12px;}',
	'.cw-empty{padding:20px;text-align:center;opacity:.65;font-size:12.5px;}',
	'@media (max-width:640px){.cw-hero{padding:12px 14px;}.cw-kv td:first-child{width:auto;white-space:normal;}}'
].join('\n');

return baseclass.extend({
	injectCss: function() {
		if (document.getElementById('cw-ui-css'))
			return;
		var el = document.createElement('style');
		el.id = 'cw-ui-css';
		el.textContent = CSS;
		document.head.appendChild(el);
	},

	pill: function(tone, text, dot) {
		var children = [];
		if (dot !== false)
			children.push(E('span', { 'class': 'cw-dot' }));
		children.push(E('span', {}, text));
		return E('span', { 'class': 'cw-pill ' + (tone || 'muted') }, children);
	},

	kpi: function(label, value, sub, tone, badgeText) {
		var colorMap = {
			ok: '#10b981',
			info: '#3b82f6',
			purple: '#8b5cf6',
			warn: '#f59e0b',
			err: '#ef4444'
		};
		var hd = [E('span', {}, label)];
		if (badgeText)
			hd.push(this.pill(tone || 'info', badgeText, false));
		return E('div', { 'class': 'cw-card' }, [
			E('div', { 'class': 'cw-kpi-label' }, hd),
			E('div', { 'class': 'cw-kpi-val', 'style': colorMap[tone] ? ('color:' + colorMap[tone]) : '' }, value),
			sub ? E('div', { 'class': 'cw-kpi-sub' }, sub) : ''
		]);
	}
});
