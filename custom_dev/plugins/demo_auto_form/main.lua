-- 示例 1：自动参数表单 UI
-- 宿主会根据 params 中的 type 与 ui 提示自动渲染原生控件、单位换算与画布拾取按钮。

ccad.command {
  name = "place_column_at",
  title = "放置测试柱",
  description = "演示点拾取(point)、标高(level)、长度(length)与下拉枚举(enum)控件",
  kind = "edit",
  params = {
    properties = {
      point = {
        type = "array",
        ui = "point",
        title = "放置位置",
        description = "点击 Pick 在平面视图上拾取坐标点",
      },
      level = {
        type = "integer",
        ui = "level",
        title = "底部标高",
        description = "自动列出当前项目中的所有标高",
      },
      height = {
        type = "number",
        ui = "length",
        default = 3.0,
        minimum = 0.5,
        title = "柱高度",
        description = "按当前项目单位显示与解析",
      },
      shape = {
        type = "string",
        enum = { "rect", "round" },
        enum_labels = { "矩形", "圆形" },
        default = "rect",
        title = "截面形状",
      },
    },
    required = { "point" },
  },
  run = function(args)
    local h = args.height or 3.0
    local res = ccad.run("column_create", {
      point = args.point,
      height = h,
      level = args.level,
    })
    print(string.format("已在 (%.2f, %.2f) 创建柱，ID = %s", args.point[1], args.point[2], tostring(res.id)))
    return res
  end,
}

ccad.command {
  name = "inspect_wall",
  title = "检查墙体信息",
  description = "演示带类别过滤的元素拾取(element + category)与结果展示页",
  kind = "query",
  params = {
    properties = {
      wall = {
        type = "integer",
        ui = "element",
        category = "wall",
        title = "目标墙体",
        description = "支持直接拾取墙体，或点击 Selection 读取当前选中墙体",
      },
    },
    required = { "wall" },
  },
  run = function(args)
    local info = ccad.run("element_get", { id = args.wall })
    print("墙体读取成功，ID = " .. tostring(args.wall))
    return info
  end,
}
