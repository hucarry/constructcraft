# 中国国标资源包 (`cn-standards`)

本目录汇总了适用于 ConstructCraft 的中国国家标准（GB）材质库、填充图案与线样式预设。

## 目录结构

- `materials/` — 国标材质库（`GB 50010`、`GB/T 700`、`GB/T 1591`、`GB/T 1499`、`GB 50176`）
  - `cn-concrete.json`：混凝土 C15–C80
  - `cn-structural-steel.json`：结构钢 Q235B–Q460C
  - `cn-rebar.json`：钢筋 HPB300 / HRB400 / HRB400E / HRB500 / HRB500E
  - `cn-masonry-mortar.json`：烧结砖、加气块、ALC 板、砂浆、石膏
  - `cn-insulation-envelope.json`：EPS、XPS、岩棉、PUR、SBS 防水卷材、平板玻璃
- `patterns/` — 国标填充图案（`GB/T 50001-2017` + 常用模型面层）
  - `gb-50001-drafting.pat`：10 种常用剖面绘图图案（Drafting）
  - `gb-model-surfaces.pat`：7 种常用砖墙/地砖/木地板模型图案（Model）
- `line-styles/` — 国标线样式预设（`GB/T 50001-2017`）
  - `gb-50001-line-styles.ccmacro`：13 种常用实线、虚线、点划线与轴线样式

## 使用方式

1. **材质库**：在软件中打开 **管理 → 材质 → 材料库…**（若已编译“中国”地区内置库，可直接选地区 **中国**；也可点击 **导入文件…** 导入 `materials/*.json`）。
2. **填充图案**：在软件中打开 **管理 → 填充图案 → 导入 .pat…**，选择 `patterns/*.pat`。
3. **线样式**：在软件中打开 **管理 → 运行宏 ∨**，选择 `line-styles/gb-50001-line-styles.ccmacro` 一键导入。

## 维护与升级验证

材质、管材和型钢的数据源位于 `crates/cc_core/assets/{materials,pipes,profiles}`。修改国标目录时，同步更新本资源包的对应文件。材质和管材按 JSON 内容校验，含地区字段；型钢按 CSV 行校验。运行 `cargo nextest run --locked -p cc_core --test cn_catalog_assets` 可单独检查两份资源。默认升级脚本也运行目录读取、地区和命令查询测试。
