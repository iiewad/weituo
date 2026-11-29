# WeUI for Work (vendored)

- `weui.min.css`：WeUI for Work，https://github.com/QMUI/weui 的 `dist/style/weui.min.css`
  （v1.1.4，commit 192b40d，MIT，见 LICENSE）。这是 weui.io/work 企业微信风格的分支，主色 #287de1。
- `weui.min.js`：https://unpkg.com/weui.js@1.2.28/dist/weui.min.js（actionsheet / confirm / toast）
- 用途：手机端 `/m` 布局（`app/views/layouts/mobile.html.erb`）单独引用，桌面端不加载。
  weui.js 是 UMD 包，用 `javascript_include_tag "weui.min"` 以普通脚本加载，页面里通过全局 `weui` 调用。
- 升级：CSS 从 QMUI/weui 仓库取新的 `dist/style/weui.min.css` 覆盖；升级后确认 weui.js 用到的
  `weui-actionsheet_toggle`、`weui-animate-slide-up/down`、`weui-hidden_abs` 等类仍在。
