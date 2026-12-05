local function check_engine()
  local preview, apply = false, false
  for _,entry in ipairs(ccad.commands()) do
    if entry.name == "structural_cuts_preview" then preview = true end
    if entry.name == "structural_cuts_apply" then apply = true end
    if preview and apply then return end
  end
  error("当前主程序缺少结构扣减命令。请保存工程，并使用包含结构扣减功能的新版 ConstructCraft 重新打开。", 0)
end

ccad.command{name="open",title="构件扣减",kind="query",run=function()
  check_engine()
  return ccad.run("levels_list",{})
end}

local params={properties={rules={type="array"},levels={type="array"},cutters={type="array"},targets={type="array"}},
  required={"rules"}}
ccad.command{name="preview",title="预览扣减",kind="query",params=params,run=function(args)
  check_engine()
  return ccad.run("structural_cuts_preview",args)
end}
ccad.command{name="apply",title="应用扣减",kind="edit",params=params,run=function(args)
  check_engine()
  return ccad.run("structural_cuts_apply",args)
end}
