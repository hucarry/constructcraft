# 水电点位 HTML 示例插件

在支持 HTML panels API 1 的 ConstructCraft 定制版中，把此目录选为开发文件夹，点击「插件 → 水电点位」。

- `plugin.toml` 定义按钮和普通 Lua 插件信息。
- `ui.toml` 定义六个独立 HTML 窗口。
- `main.lua` 注册页面入口和通信测试命令。
- `ui/index.html`、`styles.css`、`app.js` 定义主面板。
- `ui/adjust.html` 等五个页面与 `detail.js` 定义子面板。

页面数据用于界面演示。主面板「面板通信」里的「测试 Lua」会真实调用当前项目会话中的 echo 命令。

修改 HTML、CSS、JS、Lua 后，开发者模式会重新加载插件和打开的窗口。页面字段用 localStorage 保存，页面重载后可恢复。完整文档见 [HTML 面板开发与升级指南](../../../docs/html-panels.zh-CN.md)。
