'use strict';
'require baseclass';
'require fs';
'require uci';
'require ui';
'require view';

/* New-LuCI view for frpcs. Mirrors the legacy controller functionality. */
return view.extend({
	load: function() {
		return Promise.all([ uci.load('frpcs') ]);
	},

	render: function() {
		var xp = uci.get('frpcs', 'main', 'xfrpc_path') || '/usr/bin/xfrpc';
		var dl = uci.get('frpcs', 'main', 'download_url') || '';

		var map = new L.Map(null, {
			description: _('xfrpc 多实例管理 — 二进制由本界面下载，菜单与 xfrpc 解耦')
		});

		var s = map.section(L.form.Section, 'main', _('xfrpc 二进制'));
		s.option(L.form.Value, 'xfrpc_path', _('安装路径'), {
			default: '/usr/bin/xfrpc'
		});
		s.option(L.form.Value, 'download_url', _('下载 URL'), {
			default: 'https://github.com/lunone/frpcs-openwrt/releases/download/xfrpc-5.11.1004/xfrpc'
		});
		s.option(L.form.Value, 'sha256_url', _('SHA256 URL (可选)'));

		var insts = map.section(L.form.TableSection, 'instance', _('实例'), {
			addable: true,
			uciconfig: 'frpcs',
		});
		insts.option(L.form.Value, 'name', _('名称'));
		insts.option(L.form.Flag, 'enabled', _('启用'), { default: '0' });

		return map.render();
	},

	handleSaveApply: function(ev) { return L.View.prototype.handleSaveApply.apply(this, arguments); }
});
