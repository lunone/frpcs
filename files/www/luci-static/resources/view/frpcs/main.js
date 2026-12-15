'use strict';
'require view';
'require request';

/*
 * 多frpc — LuCI JS view.
 *
 * Built the honk way: E() builds the DOM, every element uses a stock LuCI
 * class, and colours come from color-mix()/theme variables.  No hand written
 * table widths and no inline backgrounds, so the active theme stays in
 * control in both light and dark modes and the table can never overflow.
 */

const STYLE = `
.frpcs-state-ok   { color: color-mix(in srgb, #2e9e5b 70%, currentColor); font-weight: 600; }
.frpcs-state-warn { color: color-mix(in srgb, #c7841a 75%, currentColor); font-weight: 600; }
.frpcs-state-bad  { color: color-mix(in srgb, #d14d4d 70%, currentColor); font-weight: 600; }
.frpcs-note { color: var(--text-color-medium); font-size: 12px; }
.frpcs-ops { display: flex; flex-wrap: wrap; gap: 4px; }
/* Section header: title on the left, actions on the right (like honk's .right). */
.frpcs-sec-head { display: flex; align-items: baseline; justify-content: space-between; flex-wrap: wrap; gap: 8px; margin-bottom: 8px; }
.frpcs-sec-head strong.cbi-section-descr { padding: 0; border: 0; font-weight: 600; }
/* Simple label/value row without the 180px form label gutter of .cbi-value. */
.frpcs-info-row { display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 10px; margin-bottom: 6px; }
.frpcs-info-label { flex: 0 0 5em; color: var(--text-color-medium); }
.frpcs-info-value { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; }
/* This page is display + link actions only; no form to save/apply/reset. */
body > #maincontent > .cbi-map > .cbi-page-actions,
.cbi-page-actions:has(~ .frpcs-page),
body:has(.frpcs-page) .cbi-page-actions { display: none; }
`;

function u() {
	return L.url.apply(L, [ 'admin/services/frpcs' ].concat(Array.prototype.slice.call(arguments)));
}

function badge(cls, text) {
	return E('em', { 'class': cls }, text);
}

return view.extend({
	load: function() {
		// LuCI's request.get() resolves to a Response object (with .json()/.text()),
		// not a plain string.  Call .json() and tolerate a raw string as well.
		return request.get(u('data')).then(function(reply) {
			if (reply && typeof reply.json === 'function')
				return reply.json();
			var text = (typeof reply === 'string') ? reply : String(reply);
			var i = text.indexOf('{');
			return JSON.parse(i > 0 ? text.slice(i) : text);
		});
	},

	render: function(data) {
		document.head.appendChild(E('style', {}, STYLE));

		const page = E('div', { 'class': 'cbi-map frpcs-page' });
		page.appendChild(E('h2', { 'name': 'content' }, [
			_('多frpc'), ' ', E('small', {}, _('frpc 多实例管理'))
		]));
		page.appendChild(E('p', { 'class': 'cbi-map-descr' },
			_('官方 frpc (fatedier/frp) 的多实例管理。程序路径在「路径设置」里指定，实例各自一份 TOML 配置。')));

		/* ---- frpc 程序 ----
		 * Plain labelled rows (not .cbi-value): the theme gives .cbi-value-title a
		 * fixed 180px right-aligned column, which leaves a big empty gutter here. */
		const stateField = [];
		if (data.installed) {
			stateField.push(badge('frpcs-state-ok', _('已安装')), ' ', data.version);
			if (data.owned)
				stateField.push(' ', E('a', { 'class': 'btn cbi-button cbi-button-remove', 'href': u('remove') }, _('删除')));
		} else if (data.exists) {
			stateField.push(badge('frpcs-state-bad', _('无法运行')), ' ',
				E('a', { 'class': 'btn cbi-button cbi-button-remove', 'href': u('remove') }, _('删除')));
		} else {
			stateField.push(badge('frpcs-state-bad', _('未安装')), ' ',
				E('a', { 'class': 'btn cbi-button cbi-button-positive', 'href': u('install') }, _('下载 frpc')));
		}

		const pathField = [ E('code', {}, data.path) ];
		if (data.installed && data.lowver)
			pathField.push(' ', badge('frpcs-state-warn', _('版本偏低')), ' ',
				E('span', { 'class': 'frpcs-note' }, _('Sakura Frp 需要 0.72.0 及以上')));

		function infoRow(label, nodes) {
			return E('div', { 'class': 'frpcs-info-row' }, [
				E('span', { 'class': 'frpcs-info-label' }, label),
				E('span', { 'class': 'frpcs-info-value' }, nodes)
			]);
		}

		const progSec = E('fieldset', { 'class': 'cbi-section' }, [
			E('div', { 'class': 'frpcs-sec-head' }, [
				E('strong', { 'class': 'cbi-section-descr' }, _('frpc 程序')),
				E('a', { 'class': 'btn cbi-button cbi-button-action', 'href': u('setting') }, _('路径设置'))
			]),
			infoRow(_('状态'), stateField),
			infoRow(_('程序路径'), pathField)
		]);
		page.appendChild(progSec);

		/* ---- 实例列表 ---- */
		const insts = Array.isArray(data.insts) ? data.insts : [];

		const addForm = E('form', { 'method': 'post', 'action': u('add'), 'class': 'cbi-section-node' }, [
			E('input', {
				'type': 'text', 'class': 'cbi-input-text', 'name': 'name',
				'placeholder': _('实例名称'), 'required': 'required',
				'title': _('支持中文、字母、数字、下划线和连字符，不能包含空格和特殊字符')
			}),
			' ',
			E('input', { 'type': 'submit', 'class': 'btn cbi-button cbi-button-add', 'value': _('添加') })
		]);

		const thead = E('thead', {}, E('tr', { 'class': 'cbi-section-table-titles' }, [
			E('th', {}, _('实例')),
			E('th', {}, _('启用')),
			E('th', {}, _('运行状态')),
			E('th', {}, _('操作'))
		]));

		const tbody = E('tbody');
		if (!insts.length) {
			tbody.appendChild(E('tr', {}, E('td', {
				'colspan': 4, 'class': 'frpcs-note', 'style': 'text-align:center'
			}, _('暂无实例，请在上方添加'))));
		}
		insts.forEach(function(ins) {
			let state;
			if (ins.state === 'conn')
				state = [ badge('frpcs-state-ok', _('运行中')), ' ',
					E('span', { 'class': 'frpcs-note' }, _('已连接 frps')) ];
			else if (ins.state === 'noconn')
				state = [ badge('frpcs-state-warn', _('运行中')), ' ',
					E('span', { 'class': 'frpcs-note' }, _('尚未连上 frps，检查配置或查看日志')) ];
			else if (ins.state === 'run')
				state = [ badge('frpcs-state-ok', _('运行中')) ];
			else if (ins.state === 'nofile')
				state = [ badge('frpcs-state-warn', _('配置缺失')), ' ',
					E('span', { 'class': 'frpcs-note' }, _('请先编辑并保存配置')) ];
			else if (ins.state === 'down')
				state = [ badge('frpcs-state-bad', _('未运行')), ' ',
					E('span', { 'class': 'frpcs-note' }, _('进程不存在')) ];
			else
				state = [ E('span', { 'class': 'frpcs-note' }, '—') ];

			const ops = E('div', { 'class': 'frpcs-ops' }, [
				E('a', { 'class': 'btn cbi-button cbi-button-edit', 'href': u('edit', ins.name) }, _('编辑')),
				ins.enabled
					? E('a', { 'class': 'btn cbi-button cbi-button-action', 'href': u('toggle', ins.section, '0') }, _('停用'))
					: E('a', { 'class': 'btn cbi-button cbi-button-positive', 'href': u('toggle', ins.section, '1') }, _('启用')),
				E('a', { 'class': 'btn cbi-button cbi-button-remove', 'href': u('delete', ins.section) }, _('删除'))
			]);

			tbody.appendChild(E('tr', { 'class': 'cbi-section-table-row' }, [
				E('td', {}, [
					E('strong', {}, ins.name), E('br'),
					E('code', { 'class': 'frpcs-note' }, '/etc/frpcs/' + ins.name + '.toml')
				]),
				E('td', {}, ins.enabled
					? badge('frpcs-state-ok', _('已启用'))
					: badge('frpcs-state-bad', _('已停用'))),
				E('td', {}, state),
				E('td', {}, ops)
			]));
		});

		const tools = E('div', { 'class': 'right' }, [
			E('a', { 'class': 'btn cbi-button cbi-button-reload', 'href': u('restart') }, _('重启服务')),
			' ',
			E('a', { 'class': 'btn cbi-button cbi-button-neutral', 'href': u('log') }, _('日志'))
		]);

		const instSec = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', { 'class': 'cbi-section-descr' }, [
				_('实例列表'),
				insts.length ? ' — ' + insts.length + ' ' + _('个实例') + ' · ' + data.running_n + ' ' + _('个运行中') : ''
			]),
			tools,
			addForm,
			E('table', { 'class': 'table cbi-section-table' }, [ thead, tbody ])
		]);
		page.appendChild(instSec);

		return page;
	}
});
