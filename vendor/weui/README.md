# WeUI (vendored)

- `weui.min.css`：https://unpkg.com/weui@2.6.24/dist/style/weui.min.css
- `weui.min.js`：https://unpkg.com/weui.js@1.2.28/dist/weui.min.js（actionsheet / confirm / toast / topTips）
- 版本：CSS 2.6.24、JS 1.2.28（Tencent，MIT，见 LICENSE / WEUI-JS-LICENSE）
- 用途：手机端 `/m` 布局（`app/views/layouts/mobile.html.erb`）单独引用，桌面端不加载。
  weui.js 是 UMD 包，用 `javascript_include_tag "weui.min"` 以普通脚本加载，页面里通过全局 `weui` 调用。
- 升级：下载新的 `weui.min.css` 覆盖本文件，并确认 `grep -o 'url([^)]*)' weui.min.css | grep -v 'data:' | grep -v '%23'` 没有任何外部字体/图片引用。

CSS 里的图标全部是内联 `data:image/svg+xml`，没有需要一起 vendor 的字体或图片。
