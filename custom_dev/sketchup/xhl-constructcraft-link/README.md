# ConstructCraft 联动（xhl-constructcraft-link）

将 SketchUp 选区构件同步到 ConstructCraft（`.ccsync`），并从 ConstructCraft 导出的 `.skp` 更新当前模型中的 CC 参考组。

## 入口与热重载

- **注册入口**：`zucca_constructcraft_link.rb`
- **热重载入口**：`zucca_constructcraft_link/main.rb`
- **命名空间**：`SuZucca::ZuccaConstructCraftLink`
- **菜单入口**：`扩展程序 → ConstructCraft 联动`
  - `发送所选构件…`
  - `发送选中构件的删除请求…`
  - `更新 CC 参考模型…`
  - `插件信息`

## 兼容属性字典

- `ConstructCraft.Link`：记录模型的 `id`、`revision` 以及参考组的 `reference` 标记。

## 本地检查

```powershell
ruby -EUTF-8 plugins/modeling/xhl-constructcraft-link/tests/logic_test.rb
python dev_tools/check.py
```
