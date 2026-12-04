# Ribbon 插件接口 API 1

定制版支持通过插件目录中的 `ribbon.toml` 声明原生功能区。界面由宿主绘制，按钮使用已注册的 Lua 命令，声明过 `ui.toml` 的命令会打开 HTML 窗口。模型编辑、参数表单、事务、撤销和权限沿用原有调用链。

接口提供选项卡、分组、大小按钮、两行或三行堆叠、下拉菜单、分裂按钮、分隔线、SVG 图标、提示文字和基于选择/视图的条件。分裂按钮主按钮会重复最近选择的命令。

这是 ConstructCraft 的声明式接口，采用常见桌面 BIM 功能区交互。Revit 的 .NET DLL、`Autodesk.Revit.UI` 类型不能直接加载。API 1 尚未提供 Ribbon 内嵌输入框、下拉选择框、单选组、滑出面板和 KeyTip 注册。参数输入使用已有命令表单或 HTML 面板。

## 使用示例

在首选项的插件开发者模式中选择发行目录的 `plugins` 文件夹。打开项目后可看到“装修工具”和“水电工具”。选中墙体时，“墙体检查”选项卡出现。

- `ribbon_tools` 的直墙和弧形墙命令实际创建模型，并支持撤销。
- `service_points_html` 的按钮打开现有 HTML 窗口，水电点位业务仍使用该插件的演示数据。

## 插件声明

保留 `plugin.toml` 与 `main.lua`，在同一目录添加以下文件。`wall`、`arc` 必须是本插件已注册的命令短名。

```toml
version = 1

[[tabs]]
id = "design"
label = "装修工具"
order = 10

[[tabs.panels]]
id = "walls"
label = "墙体工具"

[[tabs.panels.items]]
id = "draw"
kind = "split"
label = "绘制墙体"
items = [
  { id = "straight", label = "直墙", command = "wall", icon = "icons/wall.svg" },
  { id = "curved", label = "弧形墙", command = "arc", icon = "icons/wall.svg" },
]
```

| 字段或类型 | 行为 |
|---|---|
| `tabs[].id` | 插件内稳定标识。宿主使用插件 ID 与此 ID 组合，避免插件之间冲突 |
| `label` | 显示文字，支持 `%key%` 与 `locales/*.toml` |
| `order` | 选项卡及分组排序，默认 0，相同值保持加载/声明顺序 |
| `kind = "button"` | 默认类型，调用 `command` 指定的本插件命令 |
| `size = "large" / "small"` | 默认大按钮，小按钮显示图标与文字 |
| `kind = "stack"` | 2 或 3 个按钮、下拉或分裂按钮的竖向堆叠 |
| `kind = "pulldown"` | 菜单项放在 `items`，允许按钮和分隔线 |
| `kind = "split"` | 第一项按钮作为初始主操作，菜单选择后记住该操作，重载时重置 |
| `kind = "separator"` | 分组内竖向分隔或菜单内横向分隔 |
| `icon` | 插件内 SVG 相对路径，至多 64 KiB |
| `tooltip` | 提示说明，沿用宿主详细提示设置 |
| `when` | `selection`、`selection:one`、`selection:wall`、`view:floor_plan` 等，可用逗号组合 |

选项卡的 `when` 控制显示，分组/控件的 `when` 控制可用性。条件继承到子项。关闭或移除当前插件、重载后当前选项卡消失时，宿主会恢复内置功能区。功能区折叠、窄窗口分组收纳及命令执行使用宿主原有机制。

每个插件最多 8 个选项卡、每个选项卡最多 16 个分组、总计最多 256 项。文件上限 64 KiB。控件 ID 在所属分组中唯一，子项也参与检查。菜单最多 32 项，允许的层级为堆叠 → 菜单 → 按钮。声明错误会记录到插件控制台，该插件原有命令与 `plugin.toml` 按钮继续可用。

`ribbon.toml` 已被原有 TOML 文件监听覆盖。修改后使用开发模式自动重载或“重新加载插件”。普通插件不需要添加这个文件。给旧版宿主提供入口时，可继续在 `plugin.toml` 中声明兼容按钮。

## 上游源码更新

扩展集中在 `crates/cc_app/src/ribbon/plugins/`。原有 `cc_plugins` 清单格式、引擎及模型文件格式保持其现有接口。宿主接入点仅在以下两个文件。

| 文件 | 接入职责 |
|---|---|
| `plugins_ui.rs` | `Plugins::ribbon` 保存状态，插件加载完成调用 `ribbon::plugins::reload` |
| `ribbon.rs` | 注册子模块，接入自定义选项卡、标题滚动、独立行状态及自定义行渲染 |

`ribbon/plugins/mod.rs` 是 UI 适配层，复用宿主的按钮、分组、可用性和命令入口。`schema.rs` 管理 API 1 文件格式。若上游更改这些 Rust 函数，只需调整适配层与接入点，插件文件可继续使用 API 1。将来新增破坏兼容的格式时，应增加新版本解析分支，同时保留 API 1。

当前开发分支仍为 `custom/html-panels`。提交本地工作后按明确版本更新。

```powershell
git switch custom/html-panels
git status
git fetch upstream --tags
git tag --list 'v*' --sort=-version:refname
# 将 vX.Y.Z 替换成要升级的真实版本
./scripts/update-html-panels.ps1 -Version vX.Y.Z -Build
```

脚本创建 `backup/*` 与 `upgrade/*` 分支，合并所选版本。除 Cargo.lock 可按既有策略重新解析外，源码冲突保留供处理。合并后会运行 Ribbon/HTML 回归检查，`-Build` 还会编译和打包两个示例。完成验收后再把升级分支快进合并到工作分支。

单独验证可运行以下命令。

```powershell
./scripts/test-plugin-ui.ps1
# 桌面环境安装了 WebView2 时，包含原生 HTML 窗口集成测试
./scripts/test-plugin-ui.ps1 -Native
./scripts/build-html-panels.ps1
# 若源码目录中的程序正在运行，可使用独立 Cargo 输出目录
./scripts/build-html-panels.ps1 -TargetDirectory target/ribbon-package
```

构建输出的 `BUILD_INFO.json` 记录基线提交、未提交文件、Ribbon API 与 HTML API 版本。`SOURCE_COMMIT.txt` 记录基线提交，工作区有改动时需结合 `BUILD_INFO.json` 判断构建来源。

此结构减少对上游公共文件的改动，后续上游更改功能区或插件加载接口时，仍需合并和运行回归测试。
