# ConstructCraft 二次开发中文详细手册

适用于本项目的 ConstructCraft 0.16.0 定制版，Lua 插件 API 3、Ribbon API 1、HTML 面板 API 1。源码接口基线为提交 `849cc7e7`，核对日期为 2026-12-04。本文依据本地源码、现有测试和随包 CLI 的命令 Schema 编写。

启动程序时请核对实际路径。主程序的 `0.16.0` 版本号不能单独区分官方和定制构建，发行包的 `BUILD_INFO.json` 记录了接口版本及构建来源。

<a id="contents"></a>
## 目录

| 章节 | 内容 |
|---|---|
| [01 项目和版本](#project) | 工作区、三种 API、现有插件 |
| [02 环境和加载](#setup) | 开发模式、CLI、脚手架 |
| [03 插件结构](#layout) | 目录树、命令名称、调用链 |
| [04 完整入门示例](#tutorial) | Lua 建墙、Ribbon、HTML、自动化测试 |
| [05 插件清单](#manifest) | plugin.toml、按钮、设置、翻译 |
| [06 Lua 接口](#lua) | 参数、查询、事务、数据、事件 |
| [07 Ribbon 接口](#ribbon) | 选项卡、分组、堆叠、下拉、分裂按钮 |
| [08 HTML 面板](#html) | ui.toml、JavaScript API、单位和限制 |
| [09 热重载](#reload) | 监听范围、状态恢复、实际限制 |
| [10 建模命令](#model) | 墙、门窗、查询、编辑、机电 |
| [11 权限与外部工具](#permissions) | 文件、进程、网络 |
| [12 测试和排错](#testing) | 插件测试、宿主检查、问题定位 |
| [13 构建与交付](#build) | 编译脚本、发行包、构建记录 |
| [14 上游更新](#upgrade) | 分支、合并、冲突处理和回退 |
| [15 源码导航](#source) | 核心模块和定制接入点 |
| [16 常见问题](#faq) | 问题与解决路径对照 |
| [17 日常流程](#workflow) | 开发、验证、提交和文档维护 |
| [18 旧文档修正](#corrections) | 参数及行为更正 |

快速跳转到 [完整示例](#tutorial)、[Ribbon 字段表](#ribbon-fields)、[HTML 通信](#html-api)、[热重载状态表](#reload-state)、[上游更新](#upgrade)。

<a id="project"></a>
## 01 项目和版本

### 1.1 工作区目录

```text
E:/Desktop/开源revit开发测试/
├── ConstructCraft_二次开发中文手册.md     本手册的工作区阅读副本
├── ConstructCraft-圆盘源码/              独立的 ConstructCraft Git 仓库
│   ├── crates/                          Rust 模块
│   ├── docs/                            文档主文件
│   ├── examples/plugins/                源码插件示例
│   ├── scripts/                         测试、构建、升级脚本
│   └── target/                          本机编译输出
├── ConstructCraft-Ribbon插件版/          本次可运行发行包
│   ├── constructcraft.exe               GUI
│   ├── ccad.exe                         CLI
│   ├── plugins/                         随包插件副本
│   ├── SOURCE_COMMIT.txt                构建基线提交
│   └── BUILD_INFO.json                  API 和构建状态
├── ConstructCraft-HTML插件版/            较早的 HTML 面板包
├── plugins/                             工作区插件目录
│   ├── wall_builder/                    直墙、弧墙、高级建墙
│   ├── service_points_html/             指向源码示例的目录联接
│   └── bimcraft-straight-wall/           BIMCraft WASM 插件
└── BIMCraft-圆盘源码/                    另一套 BIMCraft 源码仓库
```

ConstructCraft 当前工作分支为 `custom/html-panels`。早期圆盘和原生水电界面在 `archive/native-ui-v0.16.0`。目录名称沿用了历史命名，实际内容按分支确认。

本文使用 ConstructCraft 的 TOML/Lua 插件。BIMCraft 使用另一套插件格式和 SDK，不能混用其 `plugin.json`、WASM 和坐标约定。

### 1.2 三种版本的关系

| 位置 | 含义 |
|---|---|
| plugin.toml 的 `api = 2` | 普通按钮、设置、参数 UI、事件、外部工具等 |
| plugin.toml 的 `api = 3` | 增加网络权限及构件目录提供者 |
| Lua 的 `ccad.api` | 宿主提供的 Lua 插件 API，本基线为 3 |
| ribbon.toml 的 `version = 1` | 定制 Ribbon 声明协议 |
| ui.toml 的 `version = 1` | 定制 HTML 窗口声明协议 |
| JavaScript 的 `constructcraft.api` | 页面桥接版本，本基线为 1 |

使用 Ribbon 和 HTML 的普通插件可以继续声明 `api = 2`，这三个版本号分别管理不同接口。

### 1.3 已有示例

| 插件 | 当前能力 |
|---|---|
| ribbon_tools | 原生 Ribbon、直墙与弧墙建模、参数表单、查询和撤销 |
| service_points_html | 六个窗口、状态保存、echo 通信和项目信息命令 |
| wall_builder | 直墙加门、三点弧墙、高级墙参数、门窗和备注 |

水电界面的点位、线路、管材和材料数量仍含演示数据。接入实际业务时需要实现对应 Lua 命令，再把页面操作绑定到命令。

[返回目录](#contents)

<a id="setup"></a>
## 02 环境和加载

### 2.1 所需环境

编辑插件需要当前定制版主程序、`ccad.exe` 和 UTF-8 文本编辑器。HTML 窗口需要 Windows 与 WebView2 Runtime。Lua 编辑器可用 `types/ccad.d.lua` 和 `.luarc.json` 提供补全。

修改宿主 Rust 源码还需要 Rust、Windows C++ 构建工具和 cargo-nextest。Lua、TOML、HTML、CSS、JavaScript 修改通过开发模式重载。

### 2.2 加载开发目录

在“首选项 → 文件位置”启用“插件开发者模式”，开发文件夹可以选择单插件或多插件父目录。

```text
单个插件
E:/Desktop/开源revit开发测试/ConstructCraft-圆盘源码/examples/plugins/ribbon_tools

多个插件
E:/Desktop/开源revit开发测试/ConstructCraft-Ribbon插件版/plugins
```

父目录里的子目录名称应与插件 ID 相同。安装目录与开发目录出现同 ID 时，开发目录优先。控制台会记录加载信息。

源码示例、工作区插件和发行包插件可能是不同副本。先确认加载路径再编辑，发行包不会自动同步源码目录的文件。

### 2.3 CLI 的独立会话

GUI 按钮和 HTML 桥接操作当前编辑器会话。单独运行 ccad 会建立独立会话，可以加载项目文件或使用模板；它不会自动修改已经打开的 GUI 内存模型。

下文 PowerShell 命令先设置程序路径。

```powershell
$ccad = 'E:/Desktop/开源revit开发测试/ConstructCraft-Ribbon插件版/ccad.exe'
& $ccad --version
& $ccad --help
& $ccad commands
& $ccad schema wall_create
```

### 2.4 创建脚手架

```powershell
$devRoot = 'E:/Desktop/开源revit开发测试/plugins'
& $ccad plugins new $devRoot my_wall_tools 'name=我的墙体工具'
& $ccad plugins test "$devRoot/my_wall_tools"
```

脚手架提供普通 API 2 插件、按钮、设置、Lua 示例、图标、测试和类型提示。Ribbon 和 HTML 声明按后续章节添加。已有目标目录会被拒绝。

[返回目录](#contents)

<a id="layout"></a>
## 03 插件结构

```text
my_wall_tools/
├── plugin.toml          插件清单
├── main.lua             Lua 入口
├── ribbon.toml          可选，自定义功能区
├── ui.toml              可选，HTML 窗口
├── lib/                 Lua 模块
├── locales/             翻译
│   ├── en.toml
│   └── zh-CN.toml
├── icons/               SVG 图标
├── ui/
│   ├── index.html
│   ├── styles.css
│   └── app.js
├── tests/
│   └── basic_test.lua
├── types/ccad.d.lua      编辑器补全
└── .luarc.json           LuaLS 配置
```

### 3.1 短名与全名

| 使用位置 | 示例 |
|---|---|
| Lua 注册的 name | create_wall |
| plugin.toml / ribbon.toml 的 command | create_wall |
| ui.toml 的 command | open_panel，对应窗口入口 |
| constructcraft.run | create_wall |
| CLI 的 run | my_wall_tools__create_wall |

全名由宿主拼接，插件 ID 与命令中间是两个下划线。插件 ID 最长 32 字符，使用小写字母开头、小写字母/数字/单下划线，不使用末尾或连续下划线。

### 3.2 调用关系

```text
Ribbon 按钮
  → 已注册命令
  → 若 ui.toml 声明了该命令，打开 HTML 窗口
  → 否则打开参数表单，或直接执行无参数命令

HTML 页面
  → constructcraft.run(本插件命令短名, 参数对象)
  → 宿主校验与主线程分发
  → Session 执行 Lua
  → ccad.run(引擎命令, 参数)
  → 模型修改、撤销记录、返回结果
```

[返回目录](#contents)

<a id="tutorial"></a>
## 04 完整入门示例

本例在 `plugins/my_wall_tools` 创建一个插件。“创建墙体”使用宿主参数表单，“墙体面板”打开 HTML，两个入口共用实际建墙命令。

新建 `ui` 和 `tests` 子目录，按下列文件名保存代码。若已生成脚手架，请用本节完整文件替换对应示例入口。

### 4.1 plugin.toml

```toml
id = "my_wall_tools"
name = "我的墙体工具"
version = "0.1.0"
api = 2
main = "main.lua"
description = "使用原生表单或 HTML 面板创建墙体"

[[buttons]]
command = "open_panel"
label = "墙体面板"
panel = "我的工具"

[settings.default_height]
type = "number"
default = 2.8
ui = "length"
minimum = 0.1
maximum = 20.0
title = "默认墙高"
```

### 4.2 main.lua

```lua
ccad.command {
  name = "open_panel",
  title = "墙体面板",
  kind = "query",
  run = function()
    return { interface = "HTML", version = 1 }
  end,
}

ccad.command {
  name = "create_wall",
  title = "创建墙体",
  description = "输入起点、长度和高度，长度单位为米。",
  kind = "edit",
  params = {
    properties = {
      start = { type = "array", ui = "point", title = "起点",
        items = { type = "number" }, minItems = 2, maxItems = 2 },
      length = { type = "number", ui = "length", title = "长度",
        minimum = 0.1, maximum = 100.0 },
      height = { type = "number", ui = "length", title = "高度",
        minimum = 0.1, maximum = 20.0 },
      level = { type = "integer", ui = "level", title = "底部标高" },
    },
    required = { "start", "length" },
  },
  run = function(args)
    local height = args.height or ccad.settings.default_height
    if args.length < 0.1 or args.length > 100 then
      error("墙长应在 0.1 到 100 米之间。", 0)
    end
    if height < 0.1 or height > 20 then
      error("墙高应在 0.1 到 20 米之间。", 0)
    end
    local wall = ccad.run("wall_create", {
      start = args.start,
      ["end"] = { args.start[1] + args.length, args.start[2] },
      height = height,
      level = args.level,
    })
    ccad.data.set(wall.id, { source = "my_wall_tools", revision = 1 })
    return { id = wall.id, height = height }
  end,
}

ccad.command {
  name = "wall_list",
  title = "墙体列表",
  kind = "query",
  run = function()
    return ccad.run("elements_list", { category = "wall" })
  end,
}
```

Lua 中 end 是关键字，必须使用 `["end"]` 作为字段。可选高度在 Lua 中显式使用设置值兜底，便于 CLI、HTML 和原生表单共用。

### 4.3 ribbon.toml

```toml
version = 1

[[tabs]]
id = "interior"
label = "我的装修工具"
order = 10

[[tabs.panels]]
id = "walls"
label = "墙体工具"

[[tabs.panels.items]]
id = "create"
label = "创建墙体"
command = "create_wall"
tooltip = "使用宿主参数表单输入尺寸或拾取起点"

[[tabs.panels.items]]
id = "open"
label = "墙体面板"
command = "open_panel"

[[tabs.panels.items]]
id = "query"
label = "墙体列表"
command = "wall_list"
size = "small"
```

### 4.4 ui.toml

```toml
version = 1

[[panels]]
command = "open_panel"
title = "墙体参数"
entry = "ui/index.html"
width = 420
height = 420
```

### 4.5 ui/index.html

```html
<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>墙体参数</title>
  <link rel="stylesheet" href="styles.css">
  <script src="app.js" defer></script>
</head>
<body>
  <form id="wall-form">
    <label for="length">长度（毫米）</label>
    <input id="length" type="number" value="5000" min="100" max="100000" required>
    <label for="height">高度（毫米）</label>
    <input id="height" type="number" value="2800" min="100" max="20000" required>
    <button id="create" type="submit">创建墙体</button>
    <button id="close" type="button">关闭</button>
  </form>
  <p id="status" role="status"></p>
</body>
</html>
```

### 4.6 ui/styles.css

```css
body { margin: 24px; font: 14px system-ui, sans-serif; color: #202631; background: #f6f7f9; }
form { display: grid; gap: 12px; }
input, button { box-sizing: border-box; padding: 10px; font: inherit; }
button { cursor: pointer; }
button:disabled { cursor: wait; opacity: .65; }
#status { white-space: pre-wrap; overflow-wrap: anywhere; }
```

### 4.7 ui/app.js

```javascript
const api = window.constructcraft;
const form = document.querySelector("#wall-form");
const create = document.querySelector("#create");
const status = document.querySelector("#status");

form.addEventListener("submit", async event => {
  event.preventDefault();
  if (!form.reportValidity()) return;
  const length = document.querySelector("#length").valueAsNumber / 1000;
  const height = document.querySelector("#height").valueAsNumber / 1000;
  if (!Number.isFinite(length) || !Number.isFinite(height)) {
    status.textContent = "请输入有效尺寸。";
    return;
  }
  create.disabled = true;
  try {
    const context = await api.context();
    if (!context.projectOpen) throw new Error("请先打开项目。");
    const result = await api.run("create_wall", { start: [0, 0], length, height });
    status.textContent = "已创建墙体，构件 ID 为 " + result.id;
  } catch (error) {
    status.textContent = error.message;
  } finally {
    create.disabled = false;
  }
});

document.querySelector("#close").addEventListener("click", () => {
  api.close().catch(error => { status.textContent = error.message; });
});
```

本例从原点沿 X 正方向建墙，每次点击都会新建一面墙。需要拾取时，可使用原生表单的 point 参数。HTML API 1 当前未提供直接拾取点的方法。

### 4.8 tests/basic_test.lua

```lua
local t = ccad.test

function test_creates_wall_with_height_and_plugin_data()
  local result = ccad.run("my_wall_tools__create_wall", {
    start = { 0, 0 }, length = 5, height = 3,
  })
  local wall = ccad.run("element_get", { id = result.id })
  t.near(wall.derived.length, 5, 1e-6)
  t.near(wall.params.height, 3, 1e-6)
  local data = ccad.run("plugin_data_get", { plugin = "my_wall_tools", element = result.id })
  t.eq(data.source, "my_wall_tools")
  ccad.run("undo", {})
  t.eq(#ccad.run("elements_list", { category = "wall" }), 0)
end

function test_uses_default_height()
  local result = ccad.run("my_wall_tools__create_wall", { start = { 0, 0 }, length = 2 })
  t.near(result.height, 2.8, 1e-6)
end

function test_rejects_invalid_length()
  t.fails(function()
    ccad.run("my_wall_tools__create_wall", { start = { 0, 0 }, length = 0 })
  end)
  t.eq(#ccad.run("elements_list", { category = "wall" }), 0)
end
```

测试脚本具有测试宿主的完整访问能力，可以调用 undo。插件命令内部不允许调用 undo。

### 4.9 验证和运行

```powershell
$plugin = 'E:/Desktop/开源revit开发测试/plugins/my_wall_tools'
& $ccad plugins test $plugin
& $ccad --plugins $plugin schema my_wall_tools__create_wall
& $ccad --plugins $plugin run my_wall_tools__create_wall 'start=[0,0]' length=5 height=2.8
```

最后一条在 CLI 的独立会话创建墙体。未传保存参数时仅用于验证；GUI 中加载同一插件、打开项目，再从“我的装修工具”执行并检查 Ctrl+Z。

[返回目录](#contents)

<a id="manifest"></a>
## 05 插件清单

### 5.1 plugin.toml 字段

| 字段 | 说明 |
|---|---|
| id | 稳定身份，用于命令前缀、数据、设置和缓存 |
| name | 显示名称，可使用 %key% |
| version | 插件自身版本 |
| api | 所需 Lua 插件 API |
| main | Lua 入口，默认 main.lua |
| description | 功能说明 |
| authors、license、homepage | 分发元信息 |
| permissions | files、tools、network 等请求权限 |

发布后变更 ID 会影响项目中的插件私有数据和本机设置，宜保持稳定。

### 5.2 原有按钮

```toml
[[buttons]]
command = "create_wall"
label = "创建墙体"
panel = "墙体工具"
size = "large"
icon = "icons/wall.svg"
when = "view:floor_plan"
```

普通按钮位于“插件”选项卡，每插件最多 64 个，label 和 panel 最多 64 字符。icon 可省略，提供时必须为存在的本地 SVG。size 为 large 或 small。

独立选项卡通过 ribbon.toml 创建。同一命令同时声明两处会出现两个入口，可为旧宿主保留普通按钮。

### 5.3 设置

```toml
[settings.default_height]
type = "number"
default = 2.8
ui = "length"
minimum = 0.1
maximum = 20
title = "默认墙高"

[settings.opening]
type = "string"
default = "none"
enum = ["none", "door", "window"]
enum_labels = ["无", "门", "窗"]
title = "默认洞口"
```

支持 boolean、number、integer、string，每插件最多 64 项。通过只读 `ccad.settings` 读取。父插件目录加载的配置保存在 `.settings/<id>.json`。直接加载单插件目录通常使用默认设置。

```powershell
$folder = 'E:/Desktop/开源revit开发测试/plugins'
& $ccad plugins settings $folder my_wall_tools
& $ccad plugins settings $folder my_wall_tools default_height=3.2
```

### 5.4 翻译

名称或标题可写 `%wall.create%`，对应文件采用扁平键或表结构。

```toml
# locales/zh-CN.toml
[wall]
create = "创建墙体"
```

查找顺序为当前语言、同基础语言、英语，全部缺失则显示键名。Ribbon 的 label、tooltip 支持翻译。HTML 页面文案需要自行处理，ui.toml 的 title 当前直接读取字符串。

[返回目录](#contents)

<a id="lua"></a>
## 06 Lua 接口

### 6.1 基础接口

| 接口 | 用途 |
|---|---|
| ccad.version / ccad.api | 宿主版本和 Lua 插件 API |
| ccad.plugin | 插件 id、name、version |
| ccad.settings | 当前只读设置 |
| ccad.run(name, args) | 调用命令，失败抛错 |
| ccad.try(name, args) | 成功返回值，失败返回 nil 和错误对象 |
| ccad.commands() | 当前命令目录 |
| ccad.describe(name) | 命令说明和 schema，注意与 CLI 输出字段不同 |
| ccad.array(table) | 标记 JSON 数组，适用于空数组 |
| ccad.null | 显式 JSON null |
| ccad.json.encode/decode | JSON 编解码 |
| ccad.args | 独立 Lua 脚本的输入参数 |

### 6.2 生命周期与命令种类

main.lua 在加载时注册命令、事件和目录。模型操作放在命令 run 中，加载阶段不能调用 ccad.run 操作模型。每插件有独立 Lua 状态，模块变量在命令之间保留，重载时初始化。`require("lib.geometry")` 从插件目录加载 `lib/geometry.lua`。

| kind | 行为 |
|---|---|
| query | 只查询，不能修改模型和插件项目数据 |
| edit | 默认，允许查询和修改，文件仍需授权 |
| file | 文件类命令，声明需要 files 权限 |

### 6.3 参数表单

| ui | 参数类型 | 对应控件 |
|---|---|---|
| length | number | 长度输入，显示单位按项目处理 |
| point | array | 二维坐标，支持宿主拾取 |
| element | integer | 单构件 ID，可加 category |
| elements | array | 构件列表，可加 category |
| level | integer | 标高 |
| view | integer | 视图 |
| type | integer | 构件类型，可加 category |
| material | string | 材质名称 |
| open_path / save_path | string | 文件选择，可加 extensions |

Schema 的 required 控制必填，enum 与 enum_labels 定义选项，minimum/maximum 定义范围。CLI、HTML 和原生表单来源不同，可选值在 Lua 中显式兜底，避免假定 default 总会自动注入命令参数。

### 6.4 错误与事务

一次插件编辑命令中的多次模型修改合并为一个撤销步骤。错误、预算超限等失败会回滚该次模型修改。纯查询不会产生模型撤销记录。

```lua
local value, err = ccad.try("element_get", { id = args.element })
if err then
  error("无法读取构件。" .. err.message, 0)
end
return value
```

用 ccad.try 或 pcall 捕获错误后正常返回，外层可能按成功结束。需要整体回滚时应继续抛错。

插件命令内部禁止新建/打开项目、undo/redo、language_set 和调用其他插件命令。HTML 桥接也限定在本插件注册命令。公共业务可以放在同插件的 Lua 模块。

### 6.5 状态与持久化

| 位置 | 适合存放 | 重载或保存关系 |
|---|---|---|
| Lua 模块变量 | 临时缓存 | 重载清空 |
| ccad.settings | 用户默认偏好 | 本机设置文件 |
| ccad.data | 项目与构件业务属性 | 随 .ccad 保存，支持撤销 |
| HTML localStorage | 页面偏好 | 本机 WebView 存储 |

```lua
ccad.data.set(wall.id, { source = "custom", note = "外墙" })
local data = ccad.data.get(wall.id)
if data == ccad.null then data = {} end
ccad.data.set(nil, { standard = "project-default" })
ccad.data.set(wall.id, nil)
```

get(nil) 读取项目数据，缺失返回 ccad.null。set 第一个参数 nil 表示项目级，第二个参数 nil 表示删除。单条最多 256 KiB，数据修改后仍需保存项目文件。

### 6.6 事件

| 事件 | 主要字段 |
|---|---|
| project_opened | path、new，插件重载到已有项目也可触发 |
| project_saving | path |
| project_saved | path |
| model_changed | command、added、modified、removed、truncated、other |

```lua
ccad.on("model_changed", function(event)
  print("模型变化，命令为 " .. event.command)
end)
```

最多注册 32 个处理器，在加载阶段注册。事件允许查询并维护自己的插件数据，普通模型编辑和文件操作受限。undo/redo 对应事件只允许查询。每调用最多 5 秒、5,000 万 Lua 指令，连续失败 3 次停用，重载后恢复。

### 6.7 默认预算

默认 Lua 命令预算为 60 秒、5 亿条指令、256 MiB Lua 内存。外部进程等待由任务机制处理，等待时间单独管理。实际插件应控制单次同步计算和查询的数据量。

[返回目录](#contents)

<a id="ribbon"></a>
## 07 Ribbon 接口

### 7.1 支持范围

原生绘制的自定义选项卡、分组、大小按钮、堆叠、下拉、分裂、分隔线、图标、提示和条件。沿用宿主主题、窄窗口收纳和功能区折叠。

API 1 尚未提供内嵌输入框、ComboBox、单选组、滑出面板、KeyTip，以及向任意内置选项卡注入分组。输入参数通过命令表单或 HTML 面板完成。Revit 的 .NET DLL 和 Autodesk.Revit.UI 对象需要独立适配。

<a id="ribbon-fields"></a>
### 7.2 层级与字段

```text
ribbon.toml
└── version = 1
    └── tabs[]
        └── panels[]
            └── items[]
                ├── button
                ├── separator
                ├── pulldown / split → button / separator
                └── stack → button / pulldown / split
```

| 层级 | 字段 | 规则 |
|---|---|---|
| 文件 | version | 必须为 1 |
| tabs | id、label、panels | 必需 |
| tabs | order、when | 默认 order=0，when 控制显示 |
| panels | id、label、items | 必需 |
| panels | order、when | order 控制排序，when 控制可用性 |
| item | id | 分组内唯一，嵌套子项也参与唯一性检查 |
| item | kind | button、stack、pulldown、split、separator，默认 button |
| item | label | button、pulldown、split 必需 |
| item | command | 仅 button 使用，本插件短名 |
| item | size | large/small，默认 large |
| item | icon、tooltip、when | 可选 |
| 容器 item | items | 子项数组 |

Ribbon ID 为小写字母、数字或下划线，最多 64 字节。选项卡 ID 在插件内唯一，分组 ID 在选项卡内唯一。宿主使用插件 ID 和选项卡 ID 组合，不同插件同名标签不会自动合并。

order 小的在前，相同值保持加载或声明顺序。按钮按声明排列，当前没有控件级 order。堆叠内按小控件绘制。

### 7.3 完整控件片段

以下可追加到入门示例墙体分组，命令与前文一致。

```toml
[[tabs.panels.items]]
id = "stacked_actions"
kind = "stack"
items = [
  { id = "stack_create", label = "创建墙体", command = "create_wall" },
  { id = "stack_query", label = "墙体列表", command = "wall_list" },
]

[[tabs.panels.items]]
id = "more_actions"
kind = "pulldown"
label = "更多操作"
items = [
  { id = "menu_panel", label = "墙体面板", command = "open_panel" },
  { id = "menu_divider", kind = "separator" },
  { id = "menu_query", label = "墙体列表", command = "wall_list" },
]

[[tabs.panels.items]]
id = "primary_action"
kind = "split"
label = "墙体操作"
items = [
  { id = "split_create", label = "创建墙体", command = "create_wall" },
  { id = "split_panel", label = "墙体面板", command = "open_panel" },
]
```

stack 必须有 2 或 3 项。菜单最多 32 项，只允许按钮和分隔线，且至少一个按钮。split 初始主按钮取第一项按钮，之后重复最近选择，插件重载后恢复初始项。

### 7.4 条件

| 条件 | 含义 |
|---|---|
| selection | 至少一个构件 |
| selection:one | 恰好一个构件 |
| selection:wall | 至少一个且全部为墙 |
| view:floor_plan | 当前为楼层平面 |
| selection:one,selection:wall | 同时满足 |

视图支持 floor_plan、ceiling_plan、three_d、elevation、section、legend、drafting、schedule、diagram、sheet。

tabs 的 when 控制隐藏，panel/item 的 when 控制禁用，父条件传递到子项。条件是入口可用性，业务命令仍须校验参数。

### 7.5 限制和错误

| 项目 | 限制 |
|---|---|
| 每插件选项卡 | 1—8 个 |
| 每选项卡分组 | 1—16 个 |
| 每插件总控件 | 最多 256，包含子项 |
| 声明文件 | 64 KiB |
| 标签 | 翻译后 1—100 字符 |
| tooltip | 最多 4,096 字节 |
| 图标 | 插件目录内 SVG，最多 64 KiB |

未知字段会被拒绝。无效 Ribbon 记录到插件控制台，原有命令与普通按钮仍可加载。活动选项卡消失或条件失效后，宿主恢复原有功能区入口。

[返回目录](#contents)

<a id="html"></a>
## 08 HTML 面板

### 8.1 窗口声明

| ui.toml 字段 | 规则 |
|---|---|
| version | 1 |
| panels[].command | 已注册的本插件命令短名 |
| title | 非空，最多 256 字节 |
| entry | 插件目录内 .html 文件 |
| width | 默认 400，范围 240—1600 |
| height | 默认 720，范围 180—1200 |

尺寸是创建时窗口逻辑尺寸，实际像素受桌面缩放影响。每插件最多 32 个窗口，文件最多 64 KiB。同一入口再次打开会激活已有窗口。重载优先恢复用户调整过的位置与大小。

<a id="html-api"></a>
### 8.2 JavaScript API

宿主注入 `window.constructcraft`，方法返回 Promise。

| 方法 | 行为 |
|---|---|
| context() | api、plugin、projectOpen、selection、units |
| run(command, args) | 执行当前插件命令短名，args 必须为 JSON 对象 |
| open(command) | 打开 ui.toml 中另一入口 |
| close() | 关闭当前窗口 |

```javascript
const context = await constructcraft.context();
const walls = await constructcraft.run("wall_list", {});
await constructcraft.open("open_panel");
```

selection 是调用当时的构件 ID 快照，变化后需重新获取。当前没有面向 JavaScript 的模型/选择事件订阅。打开窗口的 Promise 完成表示原生窗口/WebView 创建成功，网页初始化仍遵循 DOMContentLoaded。

GUI 的声明入口会打开窗口，CLI 调用同名命令仍执行 Lua 入口。HTML 页面应调用实际业务命令，如 create_wall。

### 8.3 单位与资源

模型长度通常为米，角度看命令说明，HTML 输入毫米需除以 1000。context().units 当前返回 m，表示桥接的模型单位，不能据此判断用户偏好的显示单位。

资源支持 HTML、CSS、JS、JSON、SVG、PNG、JPEG、WebP、WOFF2，单文件最大 8 MiB。路径限制在插件目录内，远程导航、iframe、下载和跨插件调用受容器限制。

### 8.4 请求限制

| 项目 | 当前行为 |
|---|---|
| 单条消息 | 256 KiB，UTF-8 字节 |
| 页面待处理请求 | 最多 64 |
| 受理前超时 | 30 秒 |
| 已受理 run 回传等待 | 最长 121 分钟，为外部工具等待留出空间 |
| 另一命令运行中 | 可能拒绝新调用，返回运行中错误 |
| 项目切换/关闭 | 窗口关闭，旧请求失效 |

页面在 catch 中显示错误并恢复控件。模型写入超时后先查询是否完成，避免自动重复创建。外部网络数据通过获授权的 Lua HTTP 接口处理。

[返回目录](#contents)

<a id="reload"></a>
## 09 热重载

### 9.1 检测机制

开发模式每隔约 1 秒比较文件大小和修改时间。监听 Lua、TOML、SVG、HTML、CSS、JS、JSON、PNG、JPG、JPEG、WebP、WOFF2，新增和删除也会触发。

扫描插件目录和开发目录，支持 Windows 目录联接。遍历深度受 6 层限制，文件和目录数量有约 2,000 的边界，隐藏目录跳过。大型前端依赖应放在扫描目录外，插件目录保留实际资源。

### 9.2 重载流程

1. 检测到变化后标记待重载。
2. 插件任务仍在运行或等待时推迟。
3. 重新加载插件 Lua 状态和 Ribbon 配置。
4. HTML 按插件文件快照筛选并刷新受影响窗口。
5. 状态栏及控制台显示结果。

Lua/Ribbon 当前整体重载，HTML 按插件变化筛选。同插件 Lua/TOML 变化也可能刷新它的 HTML 窗口。

<a id="reload-state"></a>
### 9.3 状态恢复表

| 状态 | 行为 |
|---|---|
| 当前项目 | 沿用当前会话，加载事件可执行初始化 |
| Ribbon 当前选项卡 | 稳定 ID 仍存在且条件满足时保留 |
| split 上次选项 | 重置 |
| Lua 运行变量 | 重新初始化 |
| HTML 窗口位置/尺寸 | 从旧窗口恢复 |
| 普通表单值/勾选/展开 | 按稳定键及控件类型恢复 |
| 焦点/文本选择/滚动 | 表单快照路径恢复 |
| 密码/文件/隐藏字段 | 排除 |
| JavaScript 内存状态 | 脚本重新执行，自行持久化 |
| 未完成页面请求 | 页面关闭/重载时拒绝旧等待 |

```html
<input id="installation-height" type="number" value="450">
<textarea name="notes"></textarea>
<details data-key="advanced"><summary>高级设置</summary></details>
<input id="temporary-value" data-cc-persist="off">
```

使用稳定 id、name 或 data-key。快照最多 256 KiB，恢复 DOM 值后，框架内部状态需要自行同步。

```javascript
window.addEventListener("constructcraft:restored", () => {
  const value = document.querySelector("#installation-height").value;
  // 将恢复后的值同步到页面状态对象，并重新计算相关显示。
});
```

### 9.4 当前边界

未做文件内容哈希，同时保留大小和时间的外部覆盖可能不触发。配置暂时写坏时布局可能被撤下，修复后下一次重载恢复；当前没有完整的“错误时保留上一份插件运行时”机制。

关闭开发模式后手动使用“重新加载插件”。Rust 代码和依赖修改需要重新编译及启动新版。

[返回目录](#contents)

<a id="model"></a>
## 10 建模命令

### 10.1 查询当前 Schema

```powershell
& $ccad schema wall_create
& $ccad schema door_create
& $ccad schema element_set
& $ccad reference | Set-Content -Encoding utf8 'E:/Desktop/开源revit开发测试/ccad_reference.md'
```

schema 输出包含 name、kind、description 和 input_schema。升级后重新查询字段，reference 可导出整套命令参考，目前内容主要为英文。

### 10.2 wall_create

| 参数 | 含义 |
|---|---|
| start、end | 必填 [x,y] 平面坐标 |
| height | 无连接高度，公制默认 3 米；英制默认见 Schema |
| level、type | ID 或名称，缺省采用引擎默认项 |
| base_offset | 底部偏移 |
| top_level、top_offset | 顶部关联标高及偏移 |
| mid | 三点圆弧中间点 |
| radius、bulge | 其他弧形定义方式，优先级见 Schema |
| through、control | 样条参数，结构见 Schema |
| location_line | Centerline、CoreCenter、FinishExterior、FinishInterior、CoreExterior、CoreInterior |
| structural | 是否结构墙 |
| slant_angle | 倾角，度，绝对值上限 75 |

```lua
local wall = ccad.run("wall_create", {
  start = { 0, 0 }, ["end"] = { 6, 0 }, height = 2.8,
})
local arc = ccad.run("wall_create", {
  start = { 0, 5 }, mid = { 3, 8 }, ["end"] = { 6, 5 }, height = 2.8,
})
```

### 10.3 门窗

以下片段在上一例 wall 变量的同一命令作用域使用。

```lua
local door = ccad.run("door_create", { wall = wall.id, offset = 1.5 })
local window = ccad.run("window_create", { wall = wall.id, offset = 4, sill = 0.9 })
```

offset 为沿墙起点到洞口中心的距离，可省略，省略 offset 和 point 时居中。wall 可明确指定宿主，也可通过 point 查找邻近墙。窗台/门槛字段为 sill。大小及默认窗台高度还受类型定义影响。

### 10.4 查询和编辑

```lua
local walls = ccad.run("elements_list", { category = "wall" })
local levels = ccad.run("levels_list", {})
local types = ccad.run("types_list", { category = "wall" })
local element = ccad.run("element_get", { id = wall.id })
ccad.run("element_set", { id = wall.id, comments = "由插件创建" })
```

element_get 的 params 是输入参数，derived 是派生信息。修改走相应 *_set 命令；params 的实际结构先查询 Schema。

### 10.5 命令目录索引

| 领域 | 常用命令 |
|---|---|
| 项目 | project_info、project_info_set、project_open、project_save |
| 构件 | categories_list、types_list、type_get、elements_list、element_get、element_set |
| 标高视图 | levels_list、level_create、level_set、views_list、view_create、view_set |
| 建筑 | wall_create、door_create、window_create、floor_create、ceiling_create、roof_create、room_create |
| 结构 | column_create、beam_create、brace_create、truss_create、steel_building_create |
| 基础钢筋 | footing_create、pile_create、pile_cap_create、rebar_create、wall_rebar_create |
| 机电 | pipe_create、conduit_create、component_place |
| 统计 | schedule_table、schedule_export_csv |
| 交换 | ifc_import、ifc_export、cad_import、skp_import、gltf_import、gltf_export |
| 出图 | view_export、sheet_export、view_render |

这是引擎命令索引，包含插件内部受限的项目或文件命令。调用前同时检查参数、命令种类和权限。

### 10.6 水电业务接入路径

点位列表返回实际构件 ID，调整命令接收 ID 和偏移，管线操作指定系统、类型、标高与坐标，材料表从模型查询汇总。

pipe_create 字段含 start、end、offset、end_offset、slope、level、system、type。component_place 字段含 position、rotation、base_offset、level、system、type。先确认系统及类型存在，再构造参数。上述是接口接入方向，当前水电示例尚未实现完整业务。

[返回目录](#contents)

<a id="permissions"></a>
## 11 权限与外部工具

### 11.1 文件

参数 ui=open_path 或 save_path 可授予对应文件方向的访问权限。extensions 使用无点扩展名，例如 `{ "json", "csv" }`。

| 接口 | 行为 |
|---|---|
| ccad.file.read(path) | 读取授权 open_path，单文件最多 64 MiB |
| ccad.file.write(path, data) | 写授权 save_path，data 为字符串或字符串列表 |
| 一次 Lua 写入 | 总计最多 256 MiB，成功后提交缓冲写入 |
| files 权限 | 为引擎文件命令提供更广泛授权，GUI 由用户配置 |

ccad.file 仍按参数授权的路径和方向检查。引擎导出命令可能已经写出文件，后续命令失败时模型回滚不一定撤销外部文件。设计导出流程时区分两者。

### 11.2 外部进程

在 plugin.toml 声明 tools 权限及 [[tools]]，用户配置工具可执行程序，Lua 用 `ccad.process.run(tool_id, request)` 调用。

请求可含 args、files、copy、outputs、timeout。结果包含退出码、stdout、stderr、truncated、timed_out 和输出 files。完整字段结构查 `docs/lua/ccad.d.lua`。

```powershell
& $ccad plugins tools 'E:/Desktop/开源revit开发测试/plugins' my_wall_tools
```

外部进程等待时保留任务进度和取消流程，新编辑或其他插件命令可能被拒绝，热重载延后。

### 11.3 网络与构件目录

使用 api=3，声明 network 权限和 allowed_hosts，GUI 中授予权限。HTTPS 主机在每次重定向时重新检查。

| 方法 | 用途 |
|---|---|
| ccad.http.get | 内容与状态码 |
| ccad.http.download | 下载到插件缓存，可验证 SHA-256 |
| ccad.http.cached | 已有缓存路径 |
| ccad.http.read_cached | 缓存内容 |
| ccad.catalog | 注册 load/search/thumbnail/prepare |

[[catalogs]] 创建构件库内的目录入口，与 Ribbon 顶部选项卡分别管理。完整结构查看源码 automation.md 的 Plugin API 3 章节。

[返回目录](#contents)

<a id="testing"></a>
## 12 测试和排错

### 12.1 插件测试

```powershell
& $ccad plugins test 'E:/Desktop/开源revit开发测试/plugins/my_wall_tools'
& $ccad plugins test 'E:/Desktop/开源revit开发测试/plugins/my_wall_tools' --filter default_height
```

每个 test_* 全局函数在独立模板项目中运行，文件顶层作为准备逻辑；没有 test_* 函数时文件顶层本身是测试。

| 断言 | 用途 |
|---|---|
| ccad.test.eq(actual, expected, message) | 深度相等 |
| ccad.test.near(actual, expected, tolerance, message) | 浮点近似，默认 1e-9 |
| ccad.test.ok(value, message) | 真值 |
| ccad.test.fails(function, pattern) | 失败，可匹配错误文字 |

验证实际几何、数据、回滚与撤销。Lua 测试不绘制 Ribbon，也不开 WebView。

### 12.2 宿主检查

```powershell
Set-Location -LiteralPath 'E:/Desktop/开源revit开发测试/ConstructCraft-圆盘源码'
./scripts/test-plugin-ui.ps1
./scripts/test-plugin-ui.ps1 -Native
cargo fmt --all -- --check
```

脚本覆盖 Ribbon、原有插件按钮、HTML 路由和文件监听。Native 额外执行 Windows 桌面和 WebView2 的窗口集成测试。

完整仓库检查按需执行。

```powershell
cargo nextest run --workspace
cargo test --workspace --doc
cargo clippy --workspace --all-targets -- -D warnings
```

Ribbon 开发阶段曾运行 563 项 cc_app 测试全部通过；后续图标调整后的 32 项插件兼容检查通过，WebView2 原生测试单独通过。结果对应当时构建，后续修改需重新验证。

当时严格 Clippy 遇到上游既有 manual_range_contains 和 drop_non_drop 告警，检查新增实现时临时通过命令行豁免两类后通过。源码未写入全局豁免，严格检查原始结果仍需区分。

### 12.3 调试信息

插件控制台显示 print、加载错误、Ribbon/HTML 声明错误和事件失败。开发模式 WebView 启用开发工具能力，JavaScript 问题可结合页面调试工具检查。

界面验收包含窗口宽度、控件禁用条件、语言切换、HTML 提交、一次撤销，以及项目保存后重新打开。

[返回目录](#contents)

<a id="build"></a>
## 13 构建与交付

### 13.1 插件分发

交付完整插件目录，包含 Lua、TOML 和实际引用资源，README 写明 Ribbon/HTML API 版本要求。项目业务数据随 .ccad 保存，本机偏好另存插件设置目录。

### 13.2 宿主构建

```powershell
Set-Location -LiteralPath 'E:/Desktop/开源revit开发测试/ConstructCraft-圆盘源码'
cargo install cargo-nextest --locked
./scripts/build-html-panels.ps1
```

默认生成 `dist/html-panels-<提交>-<时间>`，依次执行回归、构建 GUI/CLI、示例建墙测试，再复制程序和文档。

指定新的发行目录，避免覆盖正在运行的程序。

```powershell
./scripts/build-html-panels.ps1 -OutputDirectory '../ConstructCraft-Ribbon发布-01' -TargetDirectory 'target/ribbon-package'
```

OutputDirectory 必须不存在。TargetDirectory 为程序构建目标，测试脚本仍使用自己的默认 target。SkipTests 可跳过构建脚本测试步骤，使用前应已有对应验证结果。

脚本默认未开启可选 rvt 功能。需要 Revit 文件导入时，单独启用并验证相关构建配置。

### 13.3 发行记录

| 文件 | 内容 |
|---|---|
| SOURCE_COMMIT.txt | Git HEAD 基线 |
| BUILD_INFO.json | commit、dirty、changes、ribbonApi、htmlPanelApi、builtAt |
| 使用说明.md | HTML 使用说明 |
| Ribbon插件开发.md | Ribbon 专项说明 |
| 二次开发详细手册.md | 本手册副本 |

dirty=true 表示包含未提交工作区内容，单靠提交号不能还原。Git 提交不会自动重编译旧 EXE 或更新旧 BUILD_INFO。要与某提交精确对应的包，使用干净工作区重新构建。

脚本默认复制 ribbon_tools、service_points_html。其他业务插件需补充复制或加入构建清单。

[返回目录](#contents)

<a id="upgrade"></a>
## 14 上游更新

### 14.1 分支流程

```text
官方标签 vX.Y.Z
       ↓ 合并
upgrade/html-panels-版本-时间     升级和验收分支
       ↓ 验收后快进
custom/html-panels              当前工作分支

backup/html-panels-时间          升级前的提交备份
archive/native-ui-v0.16.0        早期界面原型
```

顶层目录与 ConstructCraft 源码各有独立 Git 仓库，宿主升级和提交在源码仓库执行。

### 14.2 准备

```powershell
Set-Location -LiteralPath 'E:/Desktop/开源revit开发测试/ConstructCraft-圆盘源码'
git switch custom/html-panels
git status
git remote -v
git fetch upstream --tags
git tag --list 'v*' --sort=-version:refname
```

脚本要求当前 custom/html-panels 且工作区干净。提交自己的源码、测试和文档后，选择明确发布标签。以下 vX.Y.Z 是占位符。

```powershell
./scripts/update-html-panels.ps1 -Version vX.Y.Z -Build
```

脚本创建 backup 与 upgrade 分支、合并指定标签。带 Build 执行测试和打包，省略也会运行 UI 回归。

升级前可以在源码仓库运行 `git merge-tree --write-tree --name-only HEAD vX.Y.Z` 预览指定标签的文本冲突。返回码 0 表示文本合并干净，1 表示有冲突。该命令保留当前分支和工作区。

结构扣减的引擎命令位于 `crates/cc_engine/src/commands/structural_cuts.rs`。上游修改几何连接时，重点核对 `cc_geom/src/build.rs` 中的 `apply_joins`、`closed_meshes` 和净体积计算。运行 `./scripts/test-structural-cuts.ps1` 可单独检查切割方向、实体体积、重复执行、撤销、门窗宿主墙合并后的扣减方向，以及梁墙近共面时的残面。默认升级流程还会用当前源码编译的 CLI 运行 SU 标签映射器的全部插件测试。任一项失败会中止升级验证。打包脚本还会用包内的 CLI 测试随包交付的结构扣减和 SU 映射器插件。

### 14.3 冲突处理

只有 Cargo.lock 冲突时，脚本保留本地锁文件作为起点并运行 cargo update --workspace。其他冲突在升级分支保留，需核对上游实现再处理。

重点核查 ribbon.rs 的选项卡/绘制入口、plugins_ui.rs 的加载，以及 HTML 与原有表单路由。解决后暂存对应文件，git commit -s 完成合并，再测试和打包。

源码 EXE 在运行时可分两步进行。

```powershell
./scripts/update-html-panels.ps1 -Version vX.Y.Z
./scripts/build-html-panels.ps1 -TargetDirectory target/ribbon-package
```

### 14.4 验收和合回

```powershell
$upgradeBranch = git branch --show-current
./scripts/test-plugin-ui.ps1 -Native
# 确认当前确为升级分支，完成发行包验收后再执行
 git switch custom/html-panels
 git merge --ff-only $upgradeBranch
```

验收覆盖旧插件、新 Ribbon、HTML 热重载、真实建模及撤销、旧项目读写。未完成的合并需要放弃时使用 git merge --abort，再返回工作分支。已提交的升级可在工作区干净后切回原分支，保留升级分支排查。

backup 分支仅备份 Git 内容，忽略文件、发行包和模型数据需另外保存。当前“立即更新”打开发布页面，定制接口随源码合并后重新构建交付。

### 14.5 接口维护原则

插件依赖版本化声明，宿主适配模块处理上游变化。兼容新增字段应有默认值，破坏性变化需新版本解析并保留已发布协议。即便接入点少，上游修改功能区或插件加载接口仍需解决合并和回归问题。

[返回目录](#contents)

<a id="source"></a>
## 15 源码导航

以下相对路径以 `E:/Desktop/开源revit开发测试/ConstructCraft-圆盘源码` 为根。

| 路径 | 职责 |
|---|---|
| crates/cc_core | 模型、持久化、事务、撤销 |
| crates/cc_geom | 派生几何 |
| crates/cc_engine | Session、命令目录和业务命令 |
| crates/cc_script | Lua 沙箱、JSON 转换 |
| crates/cc_plugins | 清单、注册、权限、文件、网络、测试 |
| crates/cc_cli | CLI、MCP、脚手架 |
| crates/cc_app/src/ribbon/plugins/schema.rs | Ribbon 解析和校验 |
| crates/cc_app/src/ribbon/plugins/mod.rs | 绘制适配和分发 |
| crates/cc_app/src/ribbon/plugins/tests.rs | Ribbon 回归 |
| crates/cc_app/src/ribbon.rs | 功能区接入点 |
| crates/cc_app/src/plugins_ui.rs | 插件加载及 Ribbon/HTML 重载 |
| crates/cc_app/src/plugin_form.rs | 参数表单、HTML 入口路由 |
| crates/cc_app/src/plugin_dev.rs | 文件扫描和延迟重载 |
| crates/cc_app/src/html_panels.rs | 声明、桥接校验、会话分发 |
| crates/cc_app/src/html_panels/native.rs | 原生窗口生命周期 |
| crates/cc_app/src/html_panels/bridge.js | Promise 桥接 |
| crates/cc_app/src/html_panels/form_state.js | 表单快照 |
| docs/lua/ccad.d.lua | LuaLS 和 API 声明 |
| docs/commands.md | 全部引擎命令参考 |
| docs/architecture/app.md | UI 模块维护约定 |
| scripts/test-plugin-ui.ps1 | 兼容测试 |
| scripts/build-html-panels.ps1 | 编译、复制、构建信息 |
| scripts/update-html-panels.ps1 | 上游合并 |

Ribbon 扩展修改两个宿主源码文件接入点，其余集中在 ribbon/plugins。HTML 有另外的生命周期接入，升级时需一并验证。

已有引擎命令优先从 Lua 组合；新模型能力在 cc_engine 增加命令后，由 GUI、CLI、MCP 和插件共同调用。

[返回目录](#contents)

<a id="faq"></a>
## 16 常见问题

| 现象 | 核查路径 |
|---|---|
| 自定义选项卡不出现 | 定制 EXE、开发模式、实际路径、项目是否打开、Ribbon 解析错误 |
| 普通按钮有，自定义页签没有 | 普通清单和 Ribbon 分开解析，检查 ribbon.toml 和版本 |
| unknown command | 插件 ID、命令注册、短名/全名、Lua 加载错误 |
| 按钮灰色 | when 条件、视图、选择、任务运行状态 |
| 应开网页却出现原生表单 | ui.toml 中 command 与入口短名是否一致 |
| HTML 窗口失败 | WebView2、entry 路径、尺寸、创建错误 |
| 普通浏览器没有 constructcraft | API 由定制宿主注入 |
| 页面点击无模型变化 | 是否仍使用 echo/示例命令，query/edit 是否正确 |
| JS 不能直接 run wall_create | 先调用自身 Lua 命令，再由 Lua 调用引擎 |
| 图标缺失 | 本地 SVG、路径、大小、解析和着色 |
| 保存后没更新 | 加载副本、开发模式、扫描范围、任务占用、控制台 |
| split 上次选项消失 | 重载当前会重置 |
| HTML 内存状态丢失 | 稳定键、localStorage/项目数据、restored 状态同步 |
| 重载界面暂时消失 | 检查 TOML/Lua 保存中语法错误，修复后重载 |
| CLI 修改 GUI 看不到 | 独立会话，保存再打开，或从 GUI 调用 |
| CLI 默认设置未生效 | 父插件目录、.settings 和插件 ID |
| 项目保存未包含网页偏好 | localStorage 是本机状态，需要跟项目走的数据用 ccad.data |
| EXE 拒绝访问 | 运行中的程序占用，使用独立 TargetDirectory |
| 输出目录已存在 | 换新发行目录名 |
| commit 与程序行为不同 | 检查 BUILD_INFO dirty/changes、实际 EXE 路径 |
| 上游更新后定制接口消失 | 是否使用官方 EXE，适配模块是否漏接 |

[返回目录](#contents)

<a id="workflow"></a>
## 17 日常流程

### 17.1 新增业务功能

1. 查询引擎 Schema，确定复用命令。
2. 在 Lua 注册业务，明确单位、参数和默认值。
3. 用插件测试验证结果、异常状态及撤销。
4. 添加 Ribbon 按钮或 HTML 窗口入口。
5. 保存文件，观察开发模式重载。
6. GUI 检查真实模型、撤销、保存及重新打开。
7. 更新说明并在所属仓库提交。

### 17.2 修改宿主

1. 阅读 AGENTS.md 和对应架构说明。
2. 在独立模块实现，复用现有命令、权限、控件。
3. 为新行为或回归补充验证，更新协议说明。
4. 运行插件兼容测试，涉及窗口时加 Native。
5. 编译并检查构建记录，用新 EXE 验收。
6. 使用带 Signed-off-by 的 git commit -s 提交。

### 17.3 文档维护

主文件为源码 `docs/development-guide.zh-CN.md`。根目录 `ConstructCraft_二次开发中文手册.md` 和发行包 `二次开发详细手册.md` 为阅读副本。

主文件修改后同步根目录副本，构建脚本会复制进新发行包。更新旧包文档不会更改其 EXE 和构建来源记录。

[返回目录](#contents)

<a id="corrections"></a>
## 18 旧文档修正

| 旧说明或易混点 | 当前结果 |
|---|---|
| 门窗 offset 必填 | 可省略，默认居中或用 point |
| sill_height | 当前命令使用 sill |
| category=Walls | 示例使用 wall 等 Schema 类别名 |
| Lua describe 与 CLI schema 字段混用 | Lua ccad.describe 使用 schema，CLI 输出使用 input_schema |
| 所有命令都有撤销步骤 | 修改才新增模型撤销，纯查询不会 |
| HTML 毫米可直接传模型 | 应换算为米 |
| 所有 HTML 窗口都重载 | Lua/Ribbon 整体重载，HTML 按插件快照筛选 |
| Git 提交自动更新 EXE | 需另行编译 |
| 旧 WinForms 指南即当前实现 | 旧指南是外部程序窗口，当前使用 WebView2 桥接 |

完整接口可查看源码中的 docs/lua/ccad.d.lua、docs/commands.md、docs/automation.md。定制接口查看 docs/ribbon-plugins.zh-CN.md、docs/html-panels.zh-CN.md。实际程序参数用 ccad schema 核对。

[返回目录](#contents)

