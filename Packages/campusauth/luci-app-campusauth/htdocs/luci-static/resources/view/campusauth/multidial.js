'use strict';
'require view';
'require rpc';
'require ui';
'require poll';
'require campusauth.ui as caui';

var callStatus = rpc.declare({
	object: 'luci.multidial',
	method: 'status',
	expect: {}
});

var callSaveApply = rpc.declare({
	object: 'luci.multidial',
	method: 'save_and_apply',
	params: [ 'enabled', 'mode', 'parent_iface', 'balance_mode', 'sticky_mode', 'tabs' ],
	expect: {}
});

var TAB_DEFS = [
	{
		id: 'both',
		label: '同时认证',
		hint: '填写账号后，每个账号会同时建立两条线路：一条有线通道（Windows 客户端通道）和一条无线通道（Android 客户端通道），两路同时认证并加入负载均衡。'
	},
	{
		id: 'wired',
		label: '有线认证',
		hint: '填写账号后，每个账号仅建立一条有线通道（Windows 客户端通道），认证后自动加入 CampusMWAN 负载均衡。'
	},
	{
		id: 'wireless',
		label: '无线认证',
		hint: '填写账号后，每个账号仅建立一条无线通道（Android 客户端通道），认证后自动加入 CampusMWAN 负载均衡。'
	}
];

function normalizeRows(list) {
	var out = [];
	for (var i = 0; i < 10; i++) {
		var r = (list && list[i]) ? list[i] : {};
		out.push({
			idx: i + 1,
			username: r.username || '',
			password: r.password || '',
			lines: Array.isArray(r.lines) ? r.lines : []
		});
	}
	return out;
}

return view.extend({
	_state: null,
	_activeTab: 'both',
	_dirty: false,
	_saving: false,

	load: function() {
		return callStatus().catch(function() {
			return {
				enabled: false,
				mode: 'both',
				parent_iface: 'wan',
				parent_dev: 'eth1',
				balance_mode: 'weighted',
				sticky_mode: 'flow',
				esurfing_installed: true,
				mwan_installed: true,
				summary: { total_lines: 0, ip_ready: 0, auth_running: 0, mwan_online: 0 },
				tabs: {}
			};
		});
	},

	_injectCss: function() {
		if (document.getElementById('cw-md-css')) return;
		var s = document.createElement('style');
		s.id = 'cw-md-css';
		s.textContent = [
			'.md-enable-row{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:12px;margin-bottom:8px;}',
			'.md-check{display:inline-flex;align-items:center;gap:8px;font-size:13.5px;cursor:pointer;}',
			'.md-check input[type="checkbox"]{width:16px;height:16px;margin:0;cursor:pointer;}',
			'.md-check-tip{font-size:12.5px;opacity:.72;}',
			'.md-adv{display:inline-flex;flex-wrap:wrap;align-items:center;gap:8px;font-size:12.5px;}',
			'.md-adv select,.md-adv input{height:28px;font-size:12px;padding:0 8px;border-radius:6px;}',
			'.md-summary{font-size:13px;opacity:.88;margin:6px 0 0;display:flex;flex-wrap:wrap;align-items:center;gap:8px;}',
			'.md-tabs{display:inline-flex;gap:0;border:1px solid var(--cw-bd,rgba(128,128,128,.28));border-radius:8px;overflow:hidden;margin-bottom:10px;background:var(--cw-bg,rgba(128,128,128,.04));}',
			'.md-tab{border:none;background:transparent;padding:7px 16px;font-size:13px;font-weight:500;cursor:pointer;color:inherit;transition:background .15s,color .15s;}',
			'.md-tab:not(:last-child){border-right:1px solid rgba(128,128,128,.22);}',
			'.md-tab.active{background:#2563eb;color:#fff;font-weight:600;}',
			'.md-hint{font-size:12.5px;opacity:.75;margin:0 0 12px;line-height:1.5;}',
			'.md-tbl-card{padding:0;overflow:hidden;}',
			'.md-tbl{width:100%;border-collapse:collapse;font-size:13px;}',
			'.md-tbl th{padding:10px 12px;text-align:left;font-size:12.5px;font-weight:600;opacity:.78;border-bottom:1px solid rgba(128,128,128,.22);background:rgba(128,128,128,.05);}',
			'.md-tbl td{padding:8px 12px;border-bottom:1px solid rgba(128,128,128,.14);vertical-align:middle;}',
			'.md-tbl tr:last-child td{border-bottom:none;}',
			'.md-idx{width:54px;text-align:center;font-weight:600;opacity:.8;}',
			'.md-inp{width:100%;max-width:260px;height:32px;padding:0 10px;border:1px solid rgba(128,128,128,.3);border-radius:6px;background:transparent;color:inherit;box-sizing:border-box;}',
			'.md-pwd-wrap{display:inline-flex;align-items:center;gap:4px;width:100%;max-width:260px;}',
			'.md-pwd-wrap .md-inp{flex:1;max-width:none;}',
			'.md-eye{height:32px;padding:0 8px;border:1px solid rgba(128,128,128,.28);border-radius:6px;background:transparent;color:inherit;cursor:pointer;font-size:12px;opacity:.75;}',
			'.md-status-cell{min-width:220px;font-size:12.5px;line-height:1.6;}',
			'.md-line-row{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin:2px 0;}',
			'.md-badge{display:inline-flex;align-items:center;gap:4px;padding:1px 7px;border-radius:4px;font-size:11.5px;font-weight:600;border:1px solid rgba(128,128,128,.25);}',
			'.md-badge.ok{color:#10b981;border-color:rgba(16,185,129,.4);background:rgba(16,185,129,.1);}',
			'.md-badge.warn{color:#f59e0b;border-color:rgba(245,158,11,.4);background:rgba(245,158,11,.1);}',
			'.md-badge.down{color:#ef4444;border-color:rgba(239,68,68,.38);background:rgba(239,68,68,.08);}',
			'.md-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;}',
			'.md-foot{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px;margin-top:14px;}',
			'.md-foot-l,.md-foot-r{display:flex;flex-wrap:wrap;align-items:center;gap:8px;}',
			'.md-warn-box{padding:10px 14px;border-radius:8px;border:1px solid rgba(245,158,11,.4);background:rgba(245,158,11,.08);font-size:12.5px;margin-bottom:12px;}'
		].join('\n');
		document.head.appendChild(s);
	},

	_renderLineStatus: function(lines) {
		if (!lines || !lines.length) {
			return E('span', { 'style': 'opacity:.45;' }, '—');
		}
		return E('div', {}, lines.map(function(l) {
			var stateTxt, cls;
			if (l.mwan_online && l.auth_running) {
				stateTxt = '在线';
				cls = 'ok';
			} else if (l.mwan_online) {
				stateTxt = '线路在线';
				cls = 'ok';
			} else if (l.ip && l.auth_running) {
				stateTxt = '认证中';
				cls = 'warn';
			} else if (l.ip) {
				stateTxt = '已获IP';
				cls = 'warn';
			} else {
				stateTxt = '未获IP';
				cls = 'down';
			}
			var rtt = (l.mwan_online && l.rtt_ms > 0) ? (' ' + Number(l.rtt_ms).toFixed(1) + 'ms') : '';
			return E('div', { 'class': 'md-line-row' }, [
				E('span', { 'style': 'opacity:.78;' }, l.role_label),
				E('span', { 'class': 'md-mono' }, l.ip || l.dev),
				E('span', { 'class': 'md-badge ' + cls }, stateTxt + rtt)
			]);
		}));
	},

	render: function(initial) {
		caui.injectCss();
		this._injectCss();
		var self = this;

		var data = initial || {};
		this._state = {
			enabled: !!data.enabled,
			mode: (data.mode === 'wired' || data.mode === 'wireless') ? data.mode : 'both',
			parent_iface: data.parent_iface || 'wan',
			parent_dev: data.parent_dev || 'eth1',
			balance_mode: data.balance_mode || 'weighted',
			sticky_mode: data.sticky_mode || 'flow',
			esurfing_installed: data.esurfing_installed !== false,
			mwan_installed: data.mwan_installed !== false,
			summary: data.summary || { total_lines: 0, ip_ready: 0, auth_running: 0, mwan_online: 0 },
			tabs: {
				both: normalizeRows(data.tabs && data.tabs.both),
				wired: normalizeRows(data.tabs && data.tabs.wired),
				wireless: normalizeRows(data.tabs && data.tabs.wireless)
			}
		};
		this._activeTab = this._state.mode;

		var enCb = E('input', {
			'type': 'checkbox',
			'checked': this._state.enabled ? 'checked' : null,
			'change': function(ev) {
				self._state.enabled = !!ev.target.checked;
				self._dirty = true;
			}
		});

		var balSel = E('select', {
			'class': 'cbi-input-select',
			'change': function(ev) {
				self._state.balance_mode = ev.target.value;
				self._dirty = true;
			}
		}, [
			E('option', { 'value': 'weighted', 'selected': this._state.balance_mode === 'weighted' ? 'selected' : null }, '加权负载均衡'),
			E('option', { 'value': 'lowest_rtt', 'selected': this._state.balance_mode === 'lowest_rtt' ? 'selected' : null }, '最低延迟选路'),
			E('option', { 'value': 'failover', 'selected': this._state.balance_mode === 'failover' ? 'selected' : null }, '主备故障切换')
		]);

		var parentInp = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'style': 'width:82px;',
			'value': this._state.parent_iface,
			'placeholder': 'wan',
			'title': '物理 WAN 逻辑接口名（默认 wan）',
			'input': function(ev) {
				self._state.parent_iface = (ev.target.value || 'wan').trim();
				self._dirty = true;
			}
		});

		var heroPillHost = E('span', {});
		var summaryEl = E('div', { 'class': 'md-summary' });
		var hintEl = E('p', { 'class': 'md-hint' });
		var tbody = E('tbody', {});
		var tabBtns = {};

		var updateSummary = function() {
			var sm = self._state.summary || {};
			var tot = Number(sm.total_lines) || 0;
			var ipOk = Number(sm.ip_ready) || 0;
			var authOk = Number(sm.auth_running) || 0;
			var mwOk = Number(sm.mwan_online) || 0;

			heroPillHost.innerHTML = '';
			if (!self._state.enabled) {
				heroPillHost.appendChild(caui.pill('muted', '单线模式（多拨未启用）', false));
			} else if (tot > 0 && mwOk === tot) {
				heroPillHost.appendChild(caui.pill('ok', '多拨在线 ' + mwOk + '/' + tot));
			} else if (tot > 0) {
				heroPillHost.appendChild(caui.pill('warn', '多拨就绪 ' + mwOk + '/' + tot));
			} else {
				heroPillHost.appendChild(caui.pill('warn', '已启用（未填账号）'));
			}

			summaryEl.innerHTML = '';
			summaryEl.appendChild(E('span', {},
				'共 ' + tot + ' 条线路：接口已获取 IP ' + ipOk +
				'，认证进程运行 ' + authOk +
				'，CampusMWAN 在线 ' + mwOk));
			summaryEl.appendChild(E('span', { 'class': 'md-mono', 'style': 'opacity:.65;font-size:12px;' },
				'(底层设备: ' + (self._state.parent_dev || 'eth1') + ')'));
		};

		var statusCells = [];

		var renderTable = function() {
			var tabDef = TAB_DEFS[0];
			for (var t = 0; t < TAB_DEFS.length; t++) {
				var td = TAB_DEFS[t];
				if (td.id === self._activeTab) tabDef = td;
				if (tabBtns[td.id])
					tabBtns[td.id].className = 'md-tab' + (td.id === self._activeTab ? ' active' : '');
			}
			hintEl.textContent = tabDef.hint;

			var rows = self._state.tabs[self._activeTab];
			statusCells = [];
			var frag = document.createDocumentFragment();

			rows.forEach(function(row, idx) {
				var usrInp = E('input', {
					'type': 'text',
					'class': 'md-inp',
					'value': row.username,
					'placeholder': '校园网账号（留空表示不使用）',
					'autocomplete': 'off',
					'input': function(ev) {
						row.username = ev.target.value;
						self._dirty = true;
					}
				});

				var pwdInp = E('input', {
					'type': 'password',
					'class': 'md-inp',
					'value': row.password,
					'placeholder': '密码',
					'autocomplete': 'new-password',
					'input': function(ev) {
						row.password = ev.target.value;
						self._dirty = true;
					}
				});

				var eyeBtn = E('button', {
					'type': 'button',
					'class': 'md-eye',
					'title': '显示 / 隐藏密码',
					'click': function() {
						pwdInp.type = (pwdInp.type === 'password') ? 'text' : 'password';
						eyeBtn.textContent = (pwdInp.type === 'password') ? '显' : '隐';
					}
				}, '显');

				var stTd = E('td', { 'class': 'md-status-cell' }, [self._renderLineStatus(row.lines)]);
				statusCells[idx] = stTd;

				frag.appendChild(E('tr', {}, [
					E('td', { 'class': 'md-idx' }, String(row.idx)),
					E('td', {}, [usrInp]),
					E('td', {}, [E('div', { 'class': 'md-pwd-wrap' }, [pwdInp, eyeBtn])]),
					stTd
				]));
			});

			tbody.innerHTML = '';
			tbody.appendChild(frag);
		};

		var refreshStatusOnly = function() {
			if (self._saving) return Promise.resolve();
			return callStatus().then(function(cur) {
				if (!cur) return;
				self._state.summary = cur.summary || self._state.summary;
				self._state.parent_dev = cur.parent_dev || self._state.parent_dev;
				updateSummary();

				// Update live line status cells without clobbering user input fields
				var curRows = (cur.tabs && cur.tabs[self._activeTab]) ? cur.tabs[self._activeTab] : [];
				for (var i = 0; i < 10; i++) {
					var lines = (curRows[i] && Array.isArray(curRows[i].lines)) ? curRows[i].lines : [];
					self._state.tabs[self._activeTab][i].lines = lines;
					if (statusCells[i]) {
						statusCells[i].innerHTML = '';
						statusCells[i].appendChild(self._renderLineStatus(lines));
					}
				}
			}).catch(function() {});
		};

		var tabBar = E('div', { 'class': 'md-tabs' }, TAB_DEFS.map(function(td) {
			var btn = E('button', {
				'type': 'button',
				'class': 'md-tab' + (td.id === self._activeTab ? ' active' : ''),
				'click': function() {
					self._activeTab = td.id;
					self._state.mode = td.id;
					self._dirty = true;
					renderTable();
					refreshStatusOnly();
				}
			}, td.label);
			tabBtns[td.id] = btn;
			return btn;
		}));

		var saveBtn = E('button', {
			'type': 'button',
			'class': 'cbi-button cbi-button-apply',
			'click': function() {
				if (self._saving) return;
				self._saving = true;
				saveBtn.disabled = true;
				saveBtn.textContent = '正在应用配置...';

				var payloadTabs = { both: [], wired: [], wireless: [] };
				['both', 'wired', 'wireless'].forEach(function(m) {
					self._state.tabs[m].forEach(function(r) {
						payloadTabs[m].push({
							username: (r.username || '').trim(),
							password: r.password || ''
						});
					});
				});

				callSaveApply(
					self._state.enabled,
					self._activeTab,
					self._state.parent_iface || 'wan',
					self._state.balance_mode || 'weighted',
					self._state.sticky_mode || 'flow',
					payloadTabs
				).then(function(res) {
					self._saving = false;
					self._dirty = false;
					saveBtn.disabled = false;
					saveBtn.textContent = '保存并应用';
					if (res && res.ok) {
						var msg = res.enabled
							? ('多拨配置已应用：已创建 ' + (res.line_count || 0) + ' 条 macvlan 线路并重载 CampusMWAN 与 ESurfingClient。')
							: '已关闭多拨负载均衡并回退为单线模式。';
						ui.addNotification(null, E('p', msg), 'info');
					} else {
						ui.addNotification(null, E('p', '应用失败：' + ((res && res.error) || '未知错误')), 'error');
					}
					refreshStatusOnly();
				}).catch(function(err) {
					self._saving = false;
					saveBtn.disabled = false;
					saveBtn.textContent = '保存并应用';
					ui.addNotification(null, E('p', 'RPC 调用失败：' + String(err)), 'error');
				});
			}
		}, '保存并应用');

		var refreshBtn = E('button', {
			'type': 'button',
			'class': 'cbi-button cbi-button-neutral',
			'click': function() { refreshStatusOnly(); }
		}, '刷新状态');

		updateSummary();
		renderTable();

		poll.add(function() {
			if (document.hidden || self._saving) return Promise.resolve();
			return refreshStatusOnly();
		}, 4);

		var missing = [];
		if (!this._state.esurfing_installed) missing.push('esurfingclient');
		if (!this._state.mwan_installed) missing.push('campus-mwan (mwan-core)');

		var nodes = [
			E('div', { 'class': 'cw-hero' }, [
				E('div', {}, [
					E('div', { 'class': 'cw-hero-title' }, _('多拨账号 (单线多拨)')),
					E('p', { 'class': 'cw-hero-desc' }, _('在同一根校园网 WAN 网线上为每个账号创建独立虚拟接口（macvlan）并独立运行广东天翼认证，再由 CampusMWAN（eBPF）进行负载均衡。每个选项卡最多可填写 10 组账号密码。'))
				]),
				E('div', { 'class': 'cw-hero-actions' }, [
					heroPillHost,
					E('a', {
						'class': 'cbi-button cbi-button-neutral',
						'href': L.url('admin', 'services', 'campusauth', 'esurfingclient')
					}, _('广东天翼高级配置 →'))
				])
			])
		];

		if (missing.length) {
			nodes.push(E('div', { 'class': 'md-warn-box' },
				'提示：当前固件未检测到以下依赖组件：' + missing.join('、') + '，部分多拨或认证功能可能不可用。'));
		}

		nodes.push(
			E('div', { 'class': 'cw-card' }, [
				E('div', { 'class': 'md-enable-row' }, [
					E('label', { 'class': 'md-check' }, [
						enCb,
						E('strong', {}, '启用多拨负载均衡'),
						E('span', { 'class': 'md-check-tip' }, '（取消勾选并保存后将退回为原来的单线认证模式）')
					]),
					E('div', { 'class': 'md-adv' }, [
						E('span', { 'style': 'opacity:.75;' }, '父接口:'), parentInp,
						E('span', { 'style': 'opacity:.75;' }, '选路策略:'), balSel
					])
				]),
				summaryEl
			]),
			tabBar,
			hintEl,
			E('div', { 'class': 'cw-card md-tbl-card' }, [
				E('div', { 'style': 'overflow-x:auto;' }, [
					E('table', { 'class': 'md-tbl' }, [
						E('thead', {}, E('tr', {}, [
							E('th', { 'class': 'md-idx' }, '序号'),
							E('th', {}, '校园网账号'),
							E('th', {}, '密码'),
							E('th', {}, '当前状态')
						])),
						tbody
					])
				])
			]),
			E('div', { 'class': 'md-foot' }, [
				E('div', { 'class': 'md-foot-l' }, [
					E('a', { 'class': 'cbi-button cbi-button-neutral', 'href': L.url('admin', 'network', 'campusmwan') }, 'CampusMWAN 实时面板 →'),
					E('a', { 'class': 'cbi-button cbi-button-neutral', 'href': L.url('admin', 'services', 'campusauth', 'files') }, '查看认证与多拨日志 →')
				]),
				E('div', { 'class': 'md-foot-r' }, [refreshBtn, saveBtn])
			])
		);

		return E('div', { 'class': 'cw-page' }, nodes);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
