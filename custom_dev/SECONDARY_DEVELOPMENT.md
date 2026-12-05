# ConstructCraft 二次开发完全指南（含全场景 UI 开发）

> 本目录（`custom_dev/`）为自定义二次开发专属目录，后续二开文档、定制插件源码（如 `plugins/`）与开发记录均可统一存放于此。

本文档基于当前仓库源码编写，涵盖 **Rust 原生源码级二开** 与 **Lua 插件级二开** 两条路线，并重点拆解 ConstructCraft 中的 **9 种 UI 开发场景**、约束规范与测试验收流程。

---

## 一、二开技术路线选型

ConstructCraft 采用“**核心模型与引擎命令下沉，前端与外部接口统一调用**”的分层架构：

| 维度 | 路线 A：Rust 原生源码二开 | 路线 B：Lua 插件 + 声明式/HTML UI |
|---|---|---|
| **适用场景** | 新增 BIM 构件类型、几何算法、原生交互工具、深度集成面板 | 企业定制工具集、批量建模/检查脚本、外部系统对接、快速业务表单/Web 面板 |
| **核心位置** | `cc_core` → `cc_geom` / `cc_views` → `cc_engine` → `cc_app` | 独立插件目录（`plugin.toml` + `main.lua` + 可选 `ribbon.toml` / `ui.toml`） |
| **部署方式** | 重新编译二进制分发 | 放入插件目录即可加载，支持开发者模式热重载 |
| **事务与撤销** | 通过 `Document::edit` / `Session` 自动支持 | 通过 `Session` 代理执行插件注册命令，天然支持撤销/重做 |

> [!IMPORTANT]
> **铁律**：无论是路线 A 还是路线 B，**任何用户可见的业务操作都必须先是 `cc_engine`（或插件）的可执行命令**，严禁将模型修改逻辑直接写在 `cc_app` 的 UI 事件中。这样 GUI、CLI（`ccad`）、宏脚本（`.ccmacro`）和 MCP Server 才能共享同一套能力。

---

## 二、后端核心与引擎命令开发（路线 A 基础）

### 1. 模型层（`cc_core`）与代码红线
* **单一数据源**：模型状态全部存储在 `Project` 中。
* **事务与同步**：所有修改必须通过 `Document::edit` 或 `Document::edit_merged`（用于滑块/拖拽等连续操作合并为单次撤销）执行；`EditCtx::finish` 会在同一事务内触发 `sync_*` 同步逻辑。
* **持久化兼容**：`.ccad` 为带版本号（`FORMAT_VERSION` in `persist.rs`）的 RON 文件。新增结构字段必须提供 `#[serde(default)]`，并在 `Project::repair` 中处理异常值与悬空引用。
* **全局鲁棒性红线**（见 [Cargo.toml](../Cargo.toml#L77-L86)）：
  * 禁止 `unsafe`（`unsafe_code = "forbid"`）。
  * **非测试代码禁止 panic**：Clippy 强制拒绝 `unwrap()`、`expect()`、`panic!()`、`todo!()`、`unimplemented!()`、`unreachable!()`。必须使用 `?`、`let ... else`、`ok_or(...)?` 或安全的 `get()` / `unwrap_or*`。

### 2. 注册引擎命令（`cc_engine`）
在 `crates/cc_engine/src/commands/` 下定义参数结构体并实现 `Command` trait（见 [crates/cc_engine/src/registry.rs](../crates/cc_engine/src/registry.rs#L10-L37)）：

```rust
/// 命令描述（会进入命令目录与自动生成的文档）
#[derive(Deserialize, JsonSchema)]
pub struct MyCustomCommand {
    /// 参数说明（会作为参数 Schema 的 description）
    pub target_id: ElementId,
    #[serde(default)]
    pub offset: f64,
}

impl Command for MyCustomCommand {
    const NAME: &'static str = "my_custom_command";
    const KIND: CommandKind = CommandKind::Edit; // Query | Edit | File

    fn run(self, session: &mut Session) -> Result<Value> {
        // 通过 commands::edit 执行模型修改，错误返回 EngineError
        Ok(Value::Null)
    }
}
```

**注册与测试要点**：
1. 在 `crates/cc_engine/src/registry.rs` 的 `registry!` 宏中注册该命令。
2. 每个参数字段都必须有文档注释（`docs/commands.md` 由 `cargo run -p cc_cli -- reference > docs/commands.md` 自动生成并有测试校验）。
3. `cc_engine` 采用单二进制集成测试（`autotests = false`），在 `crates/cc_engine/tests/` 新增测试文件后，必须在 `crates/cc_engine/tests/main.rs` 中声明 `mod`。

---

## 三、多种 UI 开发场景全解析

ConstructCraft 的 UI 体系覆盖从 **Rust 原生控件** 到 **插件零代码/Web 面板** 的完整光谱，请根据需求选择对应场景：

---

### 场景 1：Ribbon 功能区、快捷访问栏与上下文选项卡（Rust 原生）

**核心文件**：[crates/cc_app/src/commands.rs](../crates/cc_app/src/commands.rs)、`ribbon.rs`、`context_menu.rs`、`icons.rs`

1. **定义 `UiCommand`**：
   所有功能区按钮、快捷访问工具栏（QAT）和命令面板（`Ctrl+Shift+P`）条目都统一在 `UiCommand` 枚举中声明：
   * **显示文本与提示**：通过 `t!` 宏读取国际化文案，提示中自动附带快捷键、禁用原因及底层引擎命令名。
   * **快捷键**：支持标准组合键与双字母工具键（`is_letter_keys`，如 `WA`、`CM`），由 `app.rs::shortcuts` 统一分发。
   * **可用性控制**：在 `unavailable` 中返回不可用原因（本地化字符串），按钮会自动置灰并在悬停时解释原因。
2. **图标规范**：
   * 在 `assets/icons/ui/` 下放置 24×24 网格的 SVG 线稿（`stroke-width: 1.75`、圆角端点）。
   * `icons.rs` 会由 `resvg` 分双层光栅化并按主题着墨（`icons::Tones`），支持叠加角标（New / Import / Export / Remove）。
3. **Ribbon 布局与自适应收纳**：
   * 选项卡顺序固定为：File、Architecture、Structure、MEP、Massing & Site、Annotate、View、Insert、Manage、Plugins（有插件按钮时显示）、Modify（有选中元素时自动前置）。
   * 按钮提供三种规格：`big_button`（大图标+文字）、`medium_button`（图标+单行文字，通过 `labelled_column` 堆叠）、`small_button`（纯图标，仅用于通用编辑操作）；长列表使用 `menu_of` 下拉菜单。
   * 窗口变窄时，`ribbon.rs` 的 `Compaction` 会自动将分组降级为中等列或折叠为单个大按钮弹窗。
4. **上下文选项卡（Modify | `<Category>`）与右键菜单**：
   * 仅针对特定类别的编辑命令（如墙体翻转、屋顶连接）应放入 `commands::contextual(state)`，通过 `group_with(..., highlight: true)` 在 Modify 选项卡高亮显示，**不要**在其他常规选项卡重复放置。
   * 右键菜单在 `context_menu.rs` 中处理：`context_menu::picked` 负责选中元素后的上下文菜单，`context_menu::tool` 负责非 Select 工具激活时的右键（Cancel / Zoom to Fit）。

---

### 场景 2：标准模态对话框（Rust 原生）

**核心文件**：[crates/cc_app/src/dialog.rs](../crates/cc_app/src/dialog.rs)、[crates/cc_app/src/dialogs.rs](../crates/cc_app/src/dialogs.rs)

所有模态弹窗必须基于 `dialog::Dialog` 构建，严禁直接裸写 `egui::Window` 作为模态框：

```rust
// 示例：在 dialogs::show 中调用
let mut footer = Footer::default();
let ok = footer.primary(t!("action-ok"));      // 主操作在左（Enter 默认触发）
let cancel = footer.secondary(t!("action-cancel")); // Cancel 始终在最右
// 如有删除等危险操作，使用 footer.danger(...)
// 禁用按钮并给出原因：footer.disable(ok); footer.tip(ok, reason);
```

**关键规范**：
* **可取消事务**：如果对话框在打开期间会实时修改模型（如预览），必须使用 `dialog::session` 包裹编辑，点击 Cancel、Esc 或关闭按钮时自动通过 `Session::undo_to` 回滚。
* **防溢出强制测试**：对话框主体内容不得超出设定宽度（测试环境下溢出会触发 `dialog::overflow` panic）。**新增对话框必须添加到 `ui_tests.rs` 的 `every_dialog_keeps_its_body_inside` 测试中**，确保所有语言和字体缩放下不溢出。

---

### 场景 3：多页设置窗口、表单弹窗与列表卡片（Rust 原生）

**核心文件**：[crates/cc_app/src/settings.rs](../crates/cc_app/src/settings.rs)

当你需要开发类似“首选项（Preferences）”或参数表单、管理列表时，使用 `settings.rs` 提供的原语，不要手写简陋的 `egui::Grid`：

1. **侧边栏多页设置窗口**：
   * 使用 `Dialog::flush`（去掉默认标题栏与内边距，由侧边栏接管）配合 `settings::sidebar_layout(ui, title, height, |ui, pane| ...)`。
   * 左侧 `Pane::Sidebar` 使用 `settings::nav_item` 切换页面；右侧 `Pane::Page` 使用 `settings::page` + `settings::group` + `settings::setting`（左文右控布局）。
   * 内置控件：`switch`（自动上报为 Checkbox 供 UI 测试检索）、`segmented`、`combo`、`button`、`path_box`、`theme_cards`。
2. **轻量参数表单弹窗**：
   * 使用 `settings::columns` / `columns_n` 配合 `settings::field`（标题在输入框上方，支持 `text_edit`、`drag_wide`、`combo_items`、`file_box`、`value_row`、`callout`）。
3. **管理列表型弹窗**（如线型、相位、标高、单位）：
   * 使用 `settings::card`、`card_header`、`card_row`、`cell`、`tabs`、`badge`、`empty_state` 保持与现有管理弹窗一致的视觉与对齐。

---

### 场景 4：属性面板与双列属性网格（Rust 原生）

**核心文件**：[crates/cc_app/src/table.rs](../crates/cc_app/src/table.rs)、`properties.rs`、`engine_edit.rs`

1. **结构化绘制**：
   * 使用 `table::section`（默认展开）或 `table::section_closed`（默认折叠）创建分组。
   * 使用 `table::row` 或 `table::row_tip` 绘制双列行（左侧标签超长自动省略号并在悬停时显示完整文字）。
   * **搜索联动**：`properties::body` 会设置 `table::set_filter`，不匹配的行会被自动折叠为 0 高度不可见区域，同时保持可访问性树完整。
2. **单元格专用控件**：
   * 表格单元格扁平无边框，普通 `egui::Checkbox` 会看不清边界，**必须**使用 `table::checkbox`、`table::labeled_checkbox` 或 `table::boxed`。多个按钮并排使用 `table::button_row`。
3. **数据写回**：
   * 通过 `engine_edit::{element, element_type, view, ...}` 修改副本并自动转化为对应的 `*_set` 引擎命令。
   * 连续拖拽控件应调用 `Session::run_merged` 传入 merge key，并在 `drag_stopped()` / `lost_focus()` 时调用 `state.session.doc.break_merge()` 结束合并。

---

### 场景 5：侧边停靠面板与非模态浮窗（Rust 原生）

**核心文件**：[crates/cc_app/src/side_panels.rs](../crates/cc_app/src/side_panels.rs)、`plugin_console.rs`、`graph_ui.rs`

* **停靠侧边栏（Project Browser / Properties）**：由 `side_panels.rs` 的 `PanelLayout` 管理（支持拖拽到左右两侧、多列堆叠）。若在属性面板中扩展特定图元的定制行，应在 `properties.rs` 中按类别追加 `table::section`。
* **底部扩展工作区**（如图形化编程 `graph_ui.rs`、宏编辑器 `macro_ui.rs`）：作为视口下方的互斥面板挂载在 `AppState` 中，并注意在指针悬停/聚焦时接管快捷键。
* **非模态独立浮窗**（如插件控制台 `plugin_console.rs`）：对于不需要阻塞主画布的工具窗口，可使用非模态 `egui::Window`，并在 `UiCommand` 中通过 `selected` 状态高亮对应按钮。

---

### 场景 6：2D/3D 交互式画布工具与拾取（Rust 原生）

**核心文件**：`tools.rs`、`preselect.rs`、`modify3d.rs`、`place3d.rs`

* **2D 画布工具**：在 `Tool` 枚举中扩展新工具状态，在 `tools::handle` 中处理指针事件；复用 `tools::snap_at` / `draw_snap` 实现端点、中点、15° 角度及 Shift 正交捕捉；使用 `AppState::hint`（`StatusHint`）在状态栏提示当前操作步骤。
* **Tab 预选循环**：2D 视图下的高亮候选由 `Drawing2D::hits_at` 与 `preselect.rs` 自动管理。
* **3D 视图工具**：若新放置/修改工具需支持直接在 3D 视图操作，需在 `place3d::works_in_3d` 注册并在 `place3d::handle` / `modify3d::handle` 中通过射线拾取（`modify3d::pick_element`）与 `Frame::ppm_at` 完成三维空间交互。

---

### 场景 7：插件自动参数表单（Lua 插件 · 零 UI 代码）

**核心文件**：`crates/cc_app/src/plugin_form.rs`

如果你只编写 Lua 插件而不写任何前端代码，只要在注册命令时提供 `input_schema`（JSON Schema），宿主会自动生成原生表单对话框：

* **支持的 `ui` 提示类型**（自动映射为对应原生控件）：
  * `"length"`：按项目当前单位（mm/m/ft-in 等）格式化与解析长度输入。
  * `"element"` / `"elements"`（可附带 `category`）：自动提供 **Pick（画布拾取）** 与 **Selection（读取当前选中）** 按钮！点击 Pick 会暂时隐藏弹窗，在 2D/3D 视图中高亮符合类别的元素，点击后自动回填并恢复弹窗。
  * `"point"`：支持在平面图上直接点击拾取坐标点。
  * `"level"` / `"view"` / `"type"` / `"material"`：自动填充当前项目的标高、视图、类型、材质下拉列表。
  * `"save_path"` / `"open_path"`（可附带扩展名过滤）：生成输入框 + **Browse…** 文件选择框。
* **模式切换与运行**：用户可在表单模式与 **JSON** 模式间切换；无参数的命令会直接执行；若命令调用了外部程序（`ccad.process.run`）返回 `Pending`，表单会自动进入等待态并联动进度弹窗（`plugin_job.rs`）。

---

### 场景 8：插件声明式原生 Ribbon（Lua 插件 · `ribbon.toml` API 1）

**核心文件**：`crates/cc_app/src/ribbon/plugins/schema.rs`、`mod.rs`、参考文档 [docs/ribbon-plugins.zh-CN.md](../docs/ribbon-plugins.zh-CN.md)

在插件目录（`plugin.toml` 与 `main.lua` 同级）放置 `ribbon.toml`，即可由宿主直接绘制原生功能区选项卡：

```toml
version = 1

[[tabs]]
id = "design"
label = "%tab.design%" # 支持 locales/*.toml 本地化
order = 10
when = "view:floor_plan" # 仅在平面视图显示该选项卡

[[tabs.panels]]
id = "walls"
label = "墙体工具"

[[tabs.panels.items]]
id = "draw"
kind = "split" # 支持 button | stack | pulldown | split | separator
label = "绘制墙体"
items = [
  { id = "straight", label = "直墙", command = "wall", icon = "icons/wall.svg" },
  { id = "curved", label = "弧形墙", command = "arc", icon = "icons/wall.svg" },
]
```

**能力与边界**：
* 支持 `size = "large" / "small"`、`stack`（2~3 行竖向堆叠）、`pulldown`（下拉菜单）、`split`（分裂按钮，记住上次点击的子命令）、自定义 SVG 图标（≤ 64 KiB）以及 `when` 条件（`selection`、`selection:one`、`selection:wall`、`view:floor_plan` 等，逗号组合）。
* **限制**：每个插件最多 8 个选项卡、每卡最多 16 个分组、总计最多 256 项；暂不支持 Ribbon 内嵌输入框/下拉框，参数输入会路由到“场景 7（自动表单）”或“场景 9（HTML 面板）”。

---

### 场景 9：插件原生 HTML / WebView2 面板（Lua 插件 · `ui.toml`）

**核心文件**：[crates/cc_app/src/html_panels.rs](../crates/cc_app/src/html_panels.rs)、示例 [examples/plugins/service_points_html](../examples/plugins/service_points_html)

当插件需要复杂的表格、选项卡、富交互图表或现代化 Web UI 时，可在插件目录添加 `ui.toml`（需在 Windows 下启用 `html-panels` feature 编译宿主）：

1. **声明面板（`ui.toml`）**：
   ```toml
   version = 1

   [[panels]]
   command = "open"       # 绑定插件中已注册的 Lua 命令
   title = "水电点位"
   entry = "ui/index.html"
   width = 420
   height = 780
   ```
2. **前端桥接通信（`window.constructcraft`）**：
   宿主会自动注入桥接脚本（`bridge.js`），前端 JS 通过 Promise API 与当前插件通信：
   ```javascript
   const api = window.constructcraft;
   // 调用本插件在 main.lua 中注册的命令（带权限校验与撤销记录）
   const res = await api.run("echo", { text: "hello" });
   // 打开本插件声明的其他 HTML 面板
   await api.open("adjust");
   ```
3. **安全与热重载机制**：
   * 资源路径严格限制在插件目录内（`http://ccpanel.<plugin>`），禁止越权访问外部路径。
   * 单条消息上限 `256 KiB`，仅允许调用**当前插件自身**注册的命令。
   * 开启“插件开发者模式”时，修改 `.html`/`.css`/`.js`/`.toml`/`.svg` 会自动触发热重载，并通过 `form_state.js` 尽量保留表单输入与窗口位置尺寸。

---

## 四、国际化（i18n）、主题与测试清单

无论采用哪种原生 UI 扩展，提交代码前必须满足以下工程要求：

1. **禁止硬编码界面文本**：
   * 所有 UI 文案必须写入 `assets/i18n/*.ftl`（以 `pt-BR.ftl` 为基准，**必须同步添加到全部 13 种语言文件**中，包括 `zh-CN.ftl`、`en.ftl` 等）。
   * 代码中通过 `t!("key")` 或 `tr` 读取；测试套件会扫描源码，若发现缺失 Key 或各语言占位符不一致会直接失败。
2. **主题与无障碍标注**：
   * 颜色与字体一律从 `theme::PALETTE`（跟随 `LIGHT` / `DARK`）和 `theme::font_scale()` 获取，禁止硬编码黑白颜色或固定像素字号。
   * 自定义交互控件需调用 `Response::widget_info` 上报角色、标签和状态，以便 `egui_kittest` 自动化定位。
3. **架构文档同步**：
   * 新增或修改功能后，必须在 `docs/architecture/` 对应领域文档中更新条目（新功能需新增 bullet），不要将细节堆砌在 `AGENTS.md`。
4. **必跑验证命令**：
   ```powershell
   # 1. 代码格式与严格静态检查（含无 unwrap/panic 检查）
   cargo fmt --all -- --check
   cargo clippy --workspace --all-targets -- -D warnings

   # 2. 运行全量单元与集成测试（含对话框防溢出与 i18n 一致性测试）
   cargo nextest run --workspace
   cargo test --workspace --doc

   # 3. 若涉及 UI 外观变更，运行/更新截图快照测试
   $env:CC_UI_SNAPSHOTS="1"; cargo nextest run -p cc_app snapshots

   # 4. 若涉及 Ribbon / HTML 插件扩展，运行兼容性套件
   ./scripts/test-plugin-ui.ps1 -Native
   ```
