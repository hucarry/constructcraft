local levels = require("levels")
local openings = require("hosted_openings")
local wall_segments = require("wall_segments")
local measure = require("measure")
local sizing = require("sizing")
require("sync")

local function extract_skp_tag(elem)
  local properties = elem.params.properties
  if type(properties) ~= "table" then
    return nil
  end
  for _, pset in ipairs(properties) do
    if pset.name == "SketchUp" and type(pset.properties) == "table" then
      for _, prop in ipairs(pset.properties) do
        if prop.name == "Tag" and type(prop.value) == "table" and type(prop.value.Single) == "table" then
          local atom = prop.value.Single.value
          if type(atom) == "table" and type(atom.Text) == "string" and atom.Text ~= "" then
            return atom.Text
          end
        end
      end
    end
  end
  return nil
end

local function bounds_for_type(cache, type_id)
  if cache[type_id] == nil then
    local def = ccad.run("type_get", {type=type_id}).params.def
    cache[type_id] = measure(def) or false
  end
  return cache[type_id]
end

local function guess_category(tag, bbox)
  local lower = string.lower(tag or "")
  if string.find(lower,"door") or string.find(tag,"门") then return "door" end
  if string.find(lower, "window") or string.find(tag, "窗") then
    return "window"
  elseif string.find(lower, "wall") or string.find(tag, "墙") then
    return "wall"
  elseif string.find(lower, "col") or string.find(tag, "柱") then
    return "column"
  elseif string.find(lower, "beam") or string.find(tag, "梁") then
    return "beam"
  elseif string.find(lower, "slab") or string.find(lower, "floor") or string.find(tag, "板") then
    return "floor"
  end

  -- 几何特征兜底猜测
  if not bbox then return "keep" end
  local max_xy = math.max(bbox.dx, bbox.dy)
  local min_xy = math.min(bbox.dx, bbox.dy)
  if bbox.dz > max_xy * 2.0 then
    return "column"
  elseif bbox.dz < min_xy * 0.3 and min_xy > 0.8 then
    return "floor"
  elseif max_xy > min_xy * 2.5 and bbox.dz >= 1.5 then
    return "wall"
  elseif max_xy > min_xy * 2.5 and bbox.dz < 1.5 then
    return "beam"
  end
  return "keep"
end

ccad.command {
  name = "open_mapper",
  title = "打开 SU 标签映射器",
  kind = "query",
  run = function()
    return { opened = true }
  end,
}

ccad.command {
  name = "scan_skp_tags",
  title = "扫描 SU 标签与项目族类型",
  kind = "query",
  run = function()
    local comps = ccad.run("elements_list", { category = "component" })
    if type(comps) ~= "table" then comps = {} end

    local type_cache = {}
    local tag_groups = {}
    local tag_order = {}

    for _, item in ipairs(comps) do
      local elem = ccad.run("element_get", { id = item.id })
      local tag = extract_skp_tag(elem)
      if tag then
        local bbox = bounds_for_type(type_cache, elem.type.id)
        if not tag_groups[tag] then
          tag_groups[tag] = {
            tag = tag,
            count = 0,
            sample_dx = bbox and bbox.dx or nil,
            sample_dy = bbox and bbox.dy or nil,
            sample_dz = bbox and bbox.dz or nil,
            guessed_category = guess_category(tag, bbox),
          }
          table.insert(tag_order, tag)
        end
        tag_groups[tag].count = tag_groups[tag].count + 1
      end
    end

    local groups = {}
    for _, tag in ipairs(tag_order) do
      table.insert(groups, tag_groups[tag])
    end

    local available_types = {}
    local catalog = sizing.catalog()
    for _, cat in ipairs({ "wall", "column", "beam", "floor", "door", "window", "component" }) do
      available_types[cat] = sizing.types(catalog, cat)
    end

    return {
      groups = groups,
      available_types = available_types,
    }
  end,
}

local function place(elem, bbox, cat, target_type, structural, binding)
  local pos = elem.params.position
  local rotation = elem.params.rotation_deg or 0
  local rad = math.rad(rotation)
  local cos_a, sin_a = math.cos(rad), math.sin(rad)
  local function world(x, y)
    return {pos[1] + x*cos_a - y*sin_a, pos[2] + x*sin_a + y*cos_a}
  end
  local cx, cy = (bbox.min_x+bbox.max_x)/2, (bbox.min_y+bbox.max_y)/2
  local base = (elem.params.base_offset or 0) + bbox.min_z
  local args = {level=binding and binding.level or elem.level.id, type=target_type}
  if cat=="wall" or cat=="column" or cat=="floor" then args.structural=structural end
  if cat == "wall" or cat == "beam" then
    if bbox.wall_axis == 1 or (not bbox.wall_axis and bbox.dx >= bbox.dy) then
      args.start, args["end"] = world(bbox.min_x,cy), world(bbox.max_x,cy)
    else
      args.start, args["end"] = world(cx,bbox.min_y), world(cx,bbox.max_y)
    end
    if cat == "wall" then
      args.height, args.base_offset = bbox.dz, base
      local curve={kind="line",start=args.start,["end"]=args["end"]}
      local upper=binding and type(binding.top)=="table" and binding.top.Level
      local created=ccad.run("walls_create",{curves={curve},join=not bbox.square_ends,level=args.level,type=args.type,
        height=args.height,base_offset=args.base_offset,structural=args.structural,
        top_level=upper and upper.level or nil,top_offset=upper and upper.offset or nil})
      return {id=created.ids[1]}
    end
    args.top_offset = binding and binding.offset or base + bbox.dz
    return ccad.run("beam_create",args)
  end
  if cat == "floor" then
    if bbox.outline then
      args.boundary = {}
      for _,point in ipairs(bbox.outline.points) do
        table.insert(args.boundary,world(cx+point[1],cy+point[2]))
      end
    else
      args.boundary = {world(bbox.min_x,bbox.min_y), world(bbox.max_x,bbox.min_y),
        world(bbox.max_x,bbox.max_y), world(bbox.min_x,bbox.max_y)}
    end
    args.offset = binding and binding.offset or base + bbox.dz
    return ccad.run("floor_create",args)
  end
  args.position, args.rotation = world(cx,cy), rotation
  if cat == "column" then
    args.height = bbox.dz
    local upper=binding and type(binding.top)=="table" and binding.top.Level
    if upper then args.top_level,args.top_offset=upper.level,upper.offset end
    local column = ccad.run("column_create",args)
    local goal=binding and binding.top or "Unconnected"
    if base~=0 or (not upper and column.params.top~=goal) then
      ccad.run("element_set",{id=column.id, params={base_offset=base,top=goal}})
    end
    return column
  end
  args.base_offset = base
  return ccad.run("component_place",args)
end

local function mapping(args, apply)
  local rules, cache, pending = {}, {}, {}
  local catalog = sizing.catalog()
  local project_levels=levels.project()
  local groups = {}
  for _, rule in ipairs(args.mappings) do
    if rule.target_category ~= "keep" then
      rules[rule.tag] = rule
      groups[rule.tag] = {specs=ccad.array(), by_spec={}}
    end
  end
  local hosts, opening_tasks = nil, {}
  for _,rule in pairs(rules) do
    if openings.supports(rule.target_category) then hosts=openings.existing_hosts(project_levels); break end
  end
  local segment_cache = {}
  for _, item in ipairs(ccad.run("elements_list",{category="component"})) do
    local elem = ccad.run("element_get",{id=item.id})
    local tag = extract_skp_tag(elem)
    local rule = rules[tag]
    if rule then
      local box = bounds_for_type(cache,elem.type.id)
      local task = {elem=elem,box=box,cat=rule.target_category,tag=tag,structural=rule.structural}
      if rule.align_levels~=false then task.binding=levels.source(project_levels,elem,box,task.cat) end
      if task.cat=="wall" and box and box.outline then
        local tid=elem.type.id
        if segment_cache[tid]==nil then segment_cache[tid]=wall_segments(box) or false end
        local parts=segment_cache[tid]
        if parts then
          task.parts,task.plans=parts,{}
          for i,part in ipairs(parts) do
            local plan=sizing.resolve(catalog,rule,part)
            task.plans[i]=plan
            if plan.reason then task.reason=plan.reason end
          end
          task.plan=task.plans[1]
        else
          task.plan={reason="无法确定等厚直墙的中心线，请核对墙形"}
        end
      else
        task.plan=sizing.resolve(catalog,rule,box)
      end
      if openings.supports(task.cat) then
        table.insert(opening_tasks,task)
      else
        if hosts and task.cat=="wall" and not task.plan.reason and not task.reason then
          task.hosts={}
          for i,part in ipairs(task.parts or {box}) do
            local host=openings.planned_host({elem=elem,box=part,plan=task.plans and task.plans[i] or task.plan,structural=task.structural},catalog,project_levels)
            task.hosts[i]=host
            table.insert(hosts,host)
          end
        end
        table.insert(pending,task)
      end
    end
  end
  for _,task in ipairs(opening_tasks) do
    if not task.plan.reason then task.placement,task.reason=openings.locate(task,hosts,project_levels) end
    if task.placement and task.plan.su_opening then
      task.plan=openings.appearance(catalog,task)
    end
    table.insert(pending,task)
  end
  local review = 0
  for _,task in ipairs(pending) do
    local plan=task.plan
    local reason=task.reason or plan.reason
    if reason then review=review+1 end
    if not apply then
      local group=groups[task.tag]
      local host=task.placement and task.placement.host
      local location=host and ((host.source and "待建墙 #" or "墙 #") .. (host.source or host.id)
        .. " · 距墙起点 " .. math.floor(task.placement.offset*1000+0.5)
        .. (task.cat=="door" and " mm · 门底距宿主底 " or " mm · 窗台距墙底 ") .. math.floor(task.placement.sill*1000+0.5) .. " mm")
      if task.placement and task.placement.gap then location=location .. (task.placement.lower_lintel and " · 向下延伸门上墙并开洞" or " · 保留下墙并合并洞口上墙") end
      if task.binding then location=task.binding.description end
      local source=plan.source
      if task.cat=="floor" and task.box and task.box.outline and not reason then
        source=string.format("整块楼板 · %d 个边界点 · %s",#task.box.outline.points,source)
      end
      local name=plan.name
      if task.parts then
        local widths,seen={},{}
        for _,part in ipairs(task.parts) do
          local width=math.floor(part.wall_thickness*1000+0.5)
          if not seen[width] then table.insert(widths,width); seen[width]=true end
        end
        table.sort(widths)
        if #widths>1 then name="逐段匹配墙类型" end
        source=string.format("拆为 %d 段直墙 · %s mm",#task.parts,table.concat(widths," / "))
      end
      local key=ccad.json.encode({reason or "",source or "",plan.name or "",location or ""})
      local row=group.by_spec[key]
      if not row then
        row={action=plan.action,name=name,source=source,target=plan.target,
          reason=reason,location=location,ids=ccad.array()}
        group.by_spec[key]=row
        table.insert(group.specs,row)
      end
      table.insert(row.ids,task.elem.id)
    end
  end
  if not apply then
    local result = {}
    for tag, group in pairs(groups) do result[tag] = group.specs end
    return {groups=result, review=review}
  end
  -- The complete placement plan owns all mesh data it needs. Drop source
  -- meshes before creation so intermediate geometry builds exclude them.
  -- The plugin edit transaction restores the sources on failure or undo.
  local replaced = {}
  for _,task in ipairs(pending) do
    if not task.reason and not task.plan.reason then table.insert(replaced,task.elem.id) end
  end
  local deleted=0
  if args.delete_original ~= false and #replaced > 0 then
    deleted=#ccad.run("elements_delete",{ids=replaced}).deleted
  end
  for _, task in ipairs(pending) do
    if not task.reason and not task.plan.reason then
      local id=sizing.materialize(catalog,task.plan)
      if task.placement then
        local opening=task.placement
        openings.place(opening,id,task.cat)
      else
        for i,part in ipairs(task.parts or {task.box}) do
          local part_type=task.plans and sizing.materialize(catalog,task.plans[i]) or id
          local created=place(task.elem,part,task.cat,part_type,task.structural,task.binding)
          if task.hosts then task.hosts[i].id=created.id end
        end
      end
    end
  end
  return {converted=#replaced,deleted=deleted,review=review}
end

local params = {
  properties={mappings={type="array"}, delete_original={type="boolean", default=true}},
  required={"mappings"},
}
ccad.command {
  name="preview_tag_mapping", title="预览转换规格", kind="query", params=params,
  run=function(args) return mapping(args,false) end,
}
ccad.command {
  name="apply_tag_mapping", title="应用 SU 标签到族映射", kind="edit", params=params,
  run=function(args) return mapping(args,true) end,
}

-- Upgrade measured SU door types originally created with the default swing.
ccad.command {
  name="repair_door_symbols", title="更新 SU 推拉门平面符号", kind="edit",
  run=function()
    local symbols=require("door_symbol")
    local changed=0
    for _,row in ipairs(ccad.run("types_list",{category="door"})) do
      if row.name:match(" · SU 原门$") or row.name:match(" · SU 原门 %(%d+%)$") then
        local ty=ccad.run("type_get",{type=row.id})
        local def=ty.params.def
        local width=tonumber(def.opening.width)
        if width and symbols.apply(row.name,def,width) then
          ccad.run("type_set",{type=row.id,params={def=def}})
          changed=changed+1
        end
      end
    end
    return {updated=changed}
  end,
}

ccad.command {
  name="merge_opening_hosts", title="合并门窗宿主墙", kind="edit",
  run=function()
    for _,entry in ipairs(ccad.commands()) do
      if entry.name=="wall_merge_opening_band" then return openings.merge_previous(levels.project()) end
    end
    error("请使用包含宿主墙合并命令的新版主程序。",0)
  end,
}
