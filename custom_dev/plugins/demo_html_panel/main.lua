-- 示例 3：HTML / WebView2 面板后端命令

-- 绑定到 ui.toml 的入口命令
ccad.command {
  name = "open_panel",
  title = "打开 HTML 面板",
  kind = "query",
  run = function()
    return { opened = true }
  end,
}

-- 供 HTML 前端调用：列出当前模型中的墙体
ccad.command {
  name = "list_walls",
  title = "查询墙体列表",
  kind = "query",
  run = function()
    local walls = ccad.run("elements_list", { category = "wall" })
    if type(walls) ~= "table" then
      return { count = 0, items = {} }
    end
    return { count = #walls, items = walls }
  end,
}

-- 供 HTML 前端调用：根据坐标与高度创建一面墙（自动纳入撤销栈）
ccad.command {
  name = "create_wall",
  title = "从 HTML 创建墙体",
  kind = "edit",
  params = {
    properties = {
      x1 = { type = "number", default = 0 },
      y1 = { type = "number", default = 0 },
      x2 = { type = "number", default = 5 },
      y2 = { type = "number", default = 0 },
      height = { type = "number", default = 3 },
    },
  },
  run = function(args)
    local wall = ccad.run("wall_create", {
      start = { args.x1 or 0, args.y1 or 0 },
      ["end"] = { args.x2 or 5, args.y2 or 0 },
      height = args.height or 3,
    })
    return wall
  end,
}
