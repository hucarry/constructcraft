-- All model work belongs in Lua commands, which retain the host's undo and permissions.
for _, name in ipairs({ "open", "adjust", "connect", "path", "spec", "materials" }) do
  ccad.command {
    name = name,
    title = name,
    description = "HTML panel entry",
    kind = "query",
    run = function() return { interface = "HTML", version = 1 } end,
  }
end

ccad.command {
  name = "echo",
  title = "测试面板通信",
  description = "Return the text submitted by the HTML page.",
  kind = "query",
  params = { properties = { text = { type = "string" } }, required = { "text" } },
  run = function(args) return { text = args.text, plugin = ccad.plugin.id } end,
}

ccad.command {
  name = "context",
  title = "读取项目",
  description = "Read the active model through the plugin session.",
  kind = "query",
  run = function() return ccad.run("project_info", {}) end,
}
