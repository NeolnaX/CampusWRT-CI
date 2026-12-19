'use strict';
'require baseclass';

var CSS = [
	'.cw-page{--cw-bd:rgba(128,128,128,.2);--cw-bg:rgba(128,128,128,.045);--cw-bg2:rgba(128,128,128,.085);--cw-r:12px;font-variant-numeric:tabular-nums;}',
	'.cw-hero{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:12px;padding:16px 18px;border:1px solid var(--cw-bd);border-radius:var(--cw-r);background:var(--cw-bg);margin-bottom:14px;}',
	'.cw-hero-title{font-size:18px;font-weight:700;margin:0 0 4px 0;line-height:1.25;}',
	'.cw-hero-desc{font-size:12.5px;opacity:.75;margin:0;line-height:1.45;max-width:760px;}',
	'.cw-hero-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center;}',
	'.cw-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:12px;margin-bottom:14px;}',
	'.cw-card{padding:14px 16px;border:1px solid var(--cw-bd);border-radius:var(--cw-r);background:var(--cw-bg);margin-bottom:14px;}',
	'.cw-card-hd{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:8px;margin-bottom:10px;}',
	'.cw-card-title{font-size:13.5px;font-weight:700;margin:0;}',
	'.cw-pill{display:inline-flex;align-items:center;gap:6px;padding:3px 10px;border-radius:999px;font-size:12px;font-weight:600;border:1px solid var(--cw-bd);background:var(--cw-bg);white-space:nowrap;}',
	'.cw-pill.ok{color:#10b981;border-color:rgba(16,185,129,.35);background:rgba(16,185,129,.1);}',
	'.cw-pill.warn{color:#f59e0b;border-color:rgba(245,158,11,.35);background:rgba(245,158,11,.1);}',
	'.cw-pill.err{color:#ef4444;border-color:rgba(239,68,68,.35);background:rgba(239,68,68,.1);}',
	'.cw-pill.info{color:#3b82f6;border-color:rgba(59,130,246,.35);background:rgba(59,130,246,.1);}',
	'.cw-pill.muted{opacity:.68;}',
	'.cw-dot{width:7px;height:7px;border-radius:50%;background:currentColor;display:inline-block;flex-shrink:0;}',
	'.cw-segbar{display:flex;flex-wrap:wrap;gap:6px;padding:6px;border:1px solid var(--cw-bd);border-radius:10px;background:var(--cw-bg);margin-bottom:14px;}',
	'.cw-segbtn{display:inline-flex;align-items:center;gap:6px;padding:7px 13px;border-radius:8px;border:1px solid transparent;background:transparent;font-size:12.5px;font-weight:600;cursor:pointer;color:inherit;opacity:.76;transition:all .15s ease;}',
	'.cw-segbtn:hover{opacity:1;background:var(--cw-bg2);}',
	'.cw-segbtn.active{opacity:1;background:rgba(59,130,246,.14);border-color:rgba(59,130,246,.38);color:#3b82f6;}',
	'.cw-segdot{width:7px;height:7px;border-radius:50%;background:#10b981;display:inline-block;}',
	'.cw-chips{display:flex;flex-wrap:wrap;gap:6px;align-items:center;}',
	'.cw-term{background:#0f172a;color:#e2e8f0;padding:12px 14px;border-radius:10px;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;line-height:1.55;max-height:440px;overflow:auto;white-space:pre-wrap;word-break:break-word;margin:0;}',
	'.cw-code{width:100%;min-height:320px;box-sizing:border-box;padding:12px;border-radius:10px;border:1px solid var(--cw-bd);font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12.5px;line-height:1.5;resize:vertical;}',
	'.cw-toolbar{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:8px;margin-bottom:10px;}'
].join('\n');

return baseclass.extend({
	injectCss: function() {
		if (document.getElementById('cw-auth-css'))
			return;
		var el = document.createElement('style');
		el.id = 'cw-auth-css';
		el.textContent = CSS;
		document.head.appendChild(el);
	},

	pill: function(tone, text, dot) {
		var children = [];
		if (dot !== false)
			children.push(E('span', { 'class': 'cw-dot' }));
		children.push(E('span', {}, text));
		return E('span', { 'class': 'cw-pill ' + (tone || 'muted') }, children);
	}
});
