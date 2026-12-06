# STATUS — ConstructCraft 联动 (xhl-constructcraft-link)

- **当前版本**：`1.0.0`
- **移植来源**：`ConstructCraft-圆盘源码/custom_dev/sketchup`（`constructcraft_link`）
- **状态**：源码已按仓库独立插件规范完成移植，接入 `PluginAPI`、热重载生命周期与 `logic_test.rb` 离线检查。
- **待宿主验证**：在 SketchUp 宿主机内冷启动及热重载两次后，实测 `.ccsync` 导出与 `.skp` 参考模型更新。
