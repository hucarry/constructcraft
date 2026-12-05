-- 示例 2：声明式原生 Ribbon UI 后端命令

local function register_wall_cmd(name, title, is_arc)
  ccad.command {
    name = name,
    title = title,
    description = title,
    kind = "edit",
    params = {
      properties = {
        start = { type = "array", ui = "point", title = "起点" },
        length = { type = "number", ui = "length", default = 4.0, minimum = 0.2, title = "长度" },
        height = { type = "number", ui = "length", default = 3.0, minimum = 0.5, title = "高度" },
      },
      required = { "start" },
    },
    run = function(args)
      local len = args.length or 4.0
      local shape = {
        start = args.start,
        ["end"] = { args.start[1] + len, args.start[2] },
        height = args.height or 3.0,
      }
      if is_arc then
        shape.mid = { args.start[1] + len / 2, args.start[2] + len / 3 }
      end
      return ccad.run("wall_create", shape)
    end,
  }
end

register_wall_cmd("quick_wall", "快速直墙", false)
register_wall_cmd("quick_arc", "快速弧墙", true)

ccad.command {
  name = "wall_count",
  title = "统计墙体数量",
  kind = "query",
  run = function()
    local walls = ccad.run("elements_list", { category = "wall" })
    local count = type(walls) == "table" and #walls or 0
    print("当前模型墙体总数: " .. tostring(count))
    return { count = count }
  end,
}

ccad.command {
  name = "project_summary",
  title = "项目信息",
  kind = "query",
  run = function()
    return ccad.run("project_info", {})
  end,
}

ccad.command {
  name = "selected_wall_info",
  title = "选中墙体详情",
  kind = "query",
  params = {
    properties = {
      wall = { type = "integer", ui = "element", category = "wall", title = "墙体" },
    },
    required = { "wall" },
  },
  run = function(args)
    return ccad.run("element_get", { id = args.wall })
  end,
}
