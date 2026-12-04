# ConstructCraft HTML 插件面板

本定制版也提供 Ribbon 插件 API 1。可通过 `ribbon.toml` 创建独立选项卡、分组、堆叠、下拉和分裂按钮，再打开本文的 HTML 窗口。源码文档见 `docs/ribbon-plugins.zh-CN.md`，发行包内见 `Ribbon插件开发.md`。示例插件 `ribbon_tools` 提供实际建墙命令。

本定制版在 Windows 上提供 HTML 面板 API 1。面板由 ConstructCraft 进程内的 Wry/WebView2 创建。使用时需要 Microsoft Edge WebView2 Runtime，开发每个插件只需分发 HTML、CSS、JavaScript、Lua 和 TOML 文件。

## 使用水电点位示例

1. 启动本目录的 constructcraft.exe，打开项目。
2. 在「首选项 → 文件位置」开启「插件开发者模式」，把「开发文件夹」设为本目录的 plugins 文件夹，或源码中的 examples/plugins/service_points_html。
3. 打开「插件 → 水电点位」。底部五个按钮分别打开点位调整、链接线路、路径调整、管线规格和材料表窗口。
4. 修改 ui/styles.css 或 ui/app.js，保存后大约一秒重新加载该插件的已打开窗口。刷新时保留窗口尺寸、位置和普通表单输入。关掉开发者模式后，可用「管理 → 插件 → 重新加载插件」读取文件变化。

水电点位当前使用示例数据。展开「面板通信」，点击「测试 Lua」，会调用 main.lua 中的 echo 命令并显示返回值。

## 创建自己的面板

复制示例插件并修改 plugin.toml 的 id。保持普通 Lua 插件结构，给面板准备一个已注册的命令和功能区按钮。在 plugin.toml 旁添加 ui.toml。

```toml
version = 1

[[panels]]
command = "open"
title = "我的工具"
entry = "ui/index.html"
width = 420
height = 720
```

command 使用当前插件的命令短名。此命令通过功能区按钮或命令入口打开时，桌面版显示指定的 HTML 窗口。CLI 仍执行该 Lua 命令本身。一个插件最多声明 32 个窗口，支持多个窗口同时打开，每个命令对应一个窗口，再次点击会激活它。

窗口入口限于插件目录内的 HTML 文件。页面可以加载本地 CSS、JS、JSON、SVG、PNG、JPEG、WebP 和 WOFF2。单个资源最大 8 MiB。远程页面、iframe、网页下载和跨插件调用由面板容器禁用。网页中需要访问模型时，应调用自己的 Lua 命令。

## JavaScript 接口

主程序为页面注入 window.constructcraft，API 版本由 constructcraft.api 返回。

```javascript
const context = await constructcraft.context();
// { api: 1, plugin: "my_plugin", projectOpen: true, selection: [117], units: "m" }

const result = await constructcraft.run("my_command", { length: 5 });
await constructcraft.open("another_panel");
await constructcraft.close();
```

run 只接受当前插件注册的短命令名，由 Session 执行。Lua 继续使用 ccad.run 调用模型命令，继续使用原有文件、网络、外部工具权限和撤销事务。一次 Lua 命令只产生一个撤销步骤，失败回滚。JavaScript 用 try/catch 显示错误。打开的模型切换或关闭时，面板窗口关闭，旧页面发出的排队请求失效。

HTML 面板只是编辑器内模型的另一种入口。模型坐标仍使用米。界面显示毫米时，由插件业务代码负责换算。

一个 Lua 命令调用外部工具进入后台等待时，页面的 Promise 在任务结束后才完成，主程序沿用原有进度及取消流程。页面调用不受项目当前选择的 HTML 控件布局限制。

open 的 Promise 在原生窗口和 WebView 创建成功后完成，入口文件丢失、创建失败等情况会 reject。页面加载和初始化仍遵循 DOMContentLoaded 等网页事件。

每个页面最多保留 64 个等待请求，单条消息上限为 256 KiB，按 UTF-8 字节计算。消息过大、无法序列化、发送失败或宿主队列已满时，Promise 会 reject。请求受理前等待上限为 30 秒，已受理的 run 命令为外部工具保留最长 121 分钟的回传时间。调用方应通过 try/catch 展示失败信息，模型修改的重试由用户决定。

## 热更新与表单状态

宿主复用开发文件监听的大小和修改时间快照，按插件判断需要刷新的窗口。HTML、CSS、JS、Lua、TOML 和支持的资源文件变化都会触发检查。切换项目会关闭面板并使旧请求失效。

为 input、textarea、select 和 details 提供稳定的 id、name 或 data-key，热更新时宿主会保存并恢复值、勾选、展开状态和焦点。例如下面的输入框可以在刷新时保留尚未提交的内容。

```html
<input id="wall-height" type="number" value="2800">
<textarea name="notes"></textarea>
<details id="advanced"><summary>高级设置</summary></details>
```

密码、文件、隐藏输入属于排除类型。给元素或其父元素设置 data-cc-persist="off" 可以主动排除保存。控件类型或选择项变化时按新页面可用内容恢复，表单快照上限为 256 KiB。

恢复完成后页面收到 constructcraft:restored 事件。复杂组件的内部状态由插件自行保存和恢复，可通过这个事件同步到组件状态。示例面板使用 localStorage 保存选项，并校验旧配置中的字段，存储异常时会显示提示且保留当前窗口的交互能力。

## 开发时需要编译什么

| 修改内容 | 操作 |
|---|---|
| HTML、CSS、JS、Lua、ui.toml | 保存后热重载 |
| 新增插件及页面 | 放入插件目录并重新加载 |
| 改 Rust 面板 API 或跟进官方源码版本 | 构建一次定制主程序 |

HTML 窗口使用系统 WebView2 运行时，系统会启动 WebView2 渲染进程。插件没有自己的 EXE。

## Git 分支与上游更新

- upstream 指向官方仓库。
- custom/html-panels 是可用的定制版本分支。
- archive/native-ui-v0.16.0 保存此前圆盘和 Rust 水电面板原型。
- 更新脚本会创建 backup/* 和 upgrade/*，在升级分支上合并正式发布标签，测试通过后再合并回工作分支。

先提交自己的改动，再选择明确的正式版本标签。

```powershell
git switch custom/html-panels
git status
git fetch upstream --tags
git tag --list 'v*' --sort=-version:refname

# 把 vX.Y.Z 替换为真实的正式版本标签
.\scripts\update-html-panels.ps1 -Version vX.Y.Z -Build
```

只有 Cargo.lock 冲突时，脚本用当前锁文件和合并后的 Cargo.toml 重新解析工作区依赖。其他源码冲突由 Git 保留，脚本会停止。解决后执行 git add 和 git commit，再运行 build-html-panels.ps1。验收后切回 custom/html-panels，用 git merge --ff-only 升级分支名完成更新。失败时可以 git merge --abort，再切回 custom/html-panels。Git rerere 已启用，会记住过去的冲突解决方式供以后复用。

Windows 构建需要 Rust、Visual Studio C++ 工具链及 cargo-nextest。

```powershell
cargo install cargo-nextest --locked
.\scripts\build-html-panels.ps1
```

构建脚本运行针对面板、文件监听和原插件按钮的测试，生成带示例插件的独立目录。本定制版本的「立即更新」打开官方下载页，升级通过上述源码合并和构建流程完成。

将仓库上传到自己的 GitHub 后，可以手动运行 HTML panels Windows build 工作流，下载编译好的 artifact。需要先在自己的 GitHub 创建仓库或 Fork，再设置自己的 origin。

```powershell
git remote add origin https://github.com/YOUR_ACCOUNT/YOUR_REPOSITORY.git
git push -u origin custom/html-panels
git push origin archive/native-ui-v0.16.0
```

以后是否需要处理冲突取决于上游对插件加载和桌面代码的改动。现有 HTML 插件依赖版本化的接口，接口保持兼容时可以直接沿用。
