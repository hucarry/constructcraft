local measure = require("measure")
local sizing = require("sizing")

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
  if string.find(lower, "wall") or string.find(tag, "墙") then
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
    for _, cat in ipairs({ "wall", "column", "beam", "floor", "component" }) do
      available_types[cat] = sizing.types(catalog, cat)
    end

    return {
      groups = groups,
      available_types = available_types,
    }
  end,
}

local function place(elem, bbox, cat, target_type)
  local pos = elem.params.position
  local rotation = elem.params.rotation_deg or 0
  local rad = math.rad(rotation)
  local cos_a, sin_a = math.cos(rad), math.sin(rad)
  local function world(x, y)
    return {pos[1] + x*cos_a - y*sin_a, pos[2] + x*sin_a + y*cos_a}
  end
  local cx, cy = (bbox.min_x+bbox.max_x)/2, (bbox.min_y+bbox.max_y)/2
  local base = (elem.params.base_offset or 0) + bbox.min_z
  local args = {level=elem.level.id, type=target_type}
  if cat == "wall" or cat == "beam" then
    if bbox.dx >= bbox.dy then
      args.start, args["end"] = world(bbox.min_x,cy), world(bbox.max_x,cy)
    else
      args.start, args["end"] = world(cx,bbox.min_y), world(cx,bbox.max_y)
    end
    if cat == "wall" then
      args.height, args.base_offset = bbox.dz, base
      return ccad.run("wall_create",args)
    end
    args.top_offset = base + bbox.dz
    return ccad.run("beam_create",args)
  end
  if cat == "floor" then
    args.boundary = {world(bbox.min_x,bbox.min_y), world(bbox.max_x,bbox.min_y),
      world(bbox.max_x,bbox.max_y), world(bbox.min_x,bbox.max_y)}
    args.offset = base + bbox.dz
    return ccad.run("floor_create",args)
  end
  args.position, args.rotation = world(cx,cy), rotation
  if cat == "column" then
    args.height = bbox.dz
    local column = ccad.run("column_create",args)
    ccad.run("element_set",{id=column.id, params={base_offset=base, top="Unconnected"}})
    return column
  end
  args.base_offset = base
  return ccad.run("component_place",args)
end

local function mapping(args, apply)
  local rules, cache, pending = {}, {}, {}
  local catalog = sizing.catalog()
  local groups = {}
  for _, rule in ipairs(args.mappings) do
    if rule.target_category ~= "keep" then
      rules[rule.tag] = rule
      groups[rule.tag] = {specs=ccad.array(), by_spec={}}
    end
  end
  local review = 0
  for _, item in ipairs(ccad.run("elements_list",{category="component"})) do
    local elem = ccad.run("element_get",{id=item.id})
    local tag = extract_skp_tag(elem)
    local rule = rules[tag]
    if rule then
      local box = bounds_for_type(cache,elem.type.id)
      local plan = sizing.resolve(catalog,rule,box)
      if plan.reason then review = review + 1 end
      if apply then
        if not plan.reason then
          pending[#pending+1] = {elem=elem, box=box, cat=rule.target_category, plan=plan}
        end
      else
        local group = groups[tag]
        local key = ccad.json.encode({plan.reason or "",plan.source or "",plan.name or ""})
        local row = group.by_spec[key]
        if not row then
          row = {action=plan.action, name=plan.name, source=plan.source, target=plan.target,
            reason=plan.reason, ids=ccad.array()}
          group.by_spec[key] = row
          table.insert(group.specs,row)
        end
        table.insert(row.ids,item.id)
      end
    end
  end
  if not apply then
    local result = {}
    for tag, group in pairs(groups) do result[tag] = group.specs end
    return {groups=result, review=review}
  end
  local replaced = {}
  for _, task in ipairs(pending) do
    place(task.elem,task.box,task.cat,sizing.materialize(catalog,task.plan))
    table.insert(replaced,task.elem.id)
  end
  if args.delete_original ~= false and #replaced > 0 then ccad.run("elements_delete",{ids=replaced}) end
  return {converted=#replaced, deleted=args.delete_original ~= false and #replaced or 0, review=review}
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
