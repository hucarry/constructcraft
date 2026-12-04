local function wall_command(name, title, arc)
  ccad.command {
    name = name, title = title, description = title,
    params = { properties = {
      start = { type = "array", ui = "point", title = "%start%" },
      length = { type = "number", ui = "length", default = 5, minimum = 0.1, title = "%length%" },
      height = { type = "number", ui = "length", default = 2.8, minimum = 0.1, title = "%height%" },
      level = { type = "integer", ui = "level", title = "%level%" },
    }, required = { "start" } },
    run = function(args)
      local length = args.length or 5
      local shape = { start = args.start, ["end"] = {args.start[1] + length, args.start[2]},
        height = args.height or 2.8, level = args.level }
      if arc then shape.mid = {args.start[1] + length / 2, args.start[2] + length / 2} end
      return ccad.run("wall_create", shape)
    end,
  }
end
wall_command("wall", "%wall%", false)
wall_command("arc", "%arc%", true)
ccad.command {
  name = "info", title = "%info%", kind = "query",
  run = function() return ccad.run("project_info", {}) end,
}
ccad.command {
  name = "walls", title = "%walls%", kind = "query",
  run = function() return ccad.run("elements_list", {category = "wall"}) end,
}
