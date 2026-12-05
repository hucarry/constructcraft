-- SU 标签 ↔ 族映射器
-- 读取 SkpImport 写入的 SketchUp.Tag 属性，结合包围盒尺寸做自动预判，并支持在 HTML 面板中手动一一对应转换。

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

local function compute_local_bbox(type_info)
  local min_x, min_y, min_z = math.huge, math.huge, math.huge
  local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
  local found = false

  local def = type_info and type_info.params and type_info.params.def
  if type(def) == "table" and type(def.items) == "table" then
    for _, item in ipairs(def.items) do
      local mesh = item.shape and item.shape.Mesh
      if type(mesh) == "table" and type(mesh.vertices) == "table" then
        for _, v in ipairs(mesh.vertices) do
          if type(v) == "table" and #v >= 3 then
            found = true
            if v[1] < min_x then min_x = v[1] end
            if v[1] > max_x then max_x = v[1] end
            if v[2] < min_y then min_y = v[2] end
            if v[2] > max_y then max_y = v[2] end
            if v[3] < min_z then min_z = v[3] end
            if v[3] > max_z then max_z = v[3] end
          end
        end
      end
    end
  end

  if not found then
    return { dx = 1.0, dy = 1.0, dz = 3.0, min_x = -0.5, max_x = 0.5, min_y = -0.5, max_y = 0.5, min_z = 0, max_z = 3.0 }
  end
  return {
    dx = math.max(0.01, max_x - min_x),
    dy = math.max(0.01, max_y - min_y),
    dz = math.max(0.01, max_z - min_z),
    min_x = min_x, max_x = max_x,
    min_y = min_y, max_y = max_y,
    min_z = min_z, max_z = max_z,
  }
end

local function bounds_for_type(cache, type_id)
  if not cache[type_id] then
    cache[type_id] = compute_local_bbox(ccad.run("type_get", { type = type_id }))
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
            sample_dx = bbox.dx,
            sample_dy = bbox.dy,
            sample_dz = bbox.dz,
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
    for _, cat in ipairs({ "wall", "column", "beam", "floor", "component" }) do
      local list = ccad.run("types_list", { category = cat })
      available_types[cat] = type(list) == "table" and list or {}
    end

    return {
      groups = groups,
      available_types = available_types,
    }
  end,
}

ccad.command {
  name = "apply_tag_mapping",
  title = "应用 SU 标签到族映射",
  kind = "edit",
  params = {
    properties = {
      mappings = { type = "array" },
      delete_original = { type = "boolean", default = true },
    },
    required = { "mappings" },
  },
  run = function(args)
    local map_by_tag = {}
    for _, m in ipairs(args.mappings or {}) do
      if type(m.tag) == "string" and m.target_category and m.target_category ~= "keep" then
        map_by_tag[m.tag] = m
      end
    end

    local comps = ccad.run("elements_list", { category = "component" })
    if type(comps) ~= "table" then comps = {} end

    local type_cache = {}
    local replaced = {}

    for _, item in ipairs(comps) do
      local elem = ccad.run("element_get", { id = item.id })
      local tag = extract_skp_tag(elem)
      local rule = tag and map_by_tag[tag]
      if rule then
        local bbox = bounds_for_type(type_cache, elem.type.id)
        local pos = elem.params and elem.params.position or { 0, 0 }
        local rot_deg = elem.params and elem.params.rotation_deg or 0
        local base_z = elem.params and elem.params.base_offset or 0
        local rad = math.rad(rot_deg)
        local cos_a, sin_a = math.cos(rad), math.sin(rad)

        local function to_world(lx, ly)
          return { pos[1] + lx * cos_a - ly * sin_a, pos[2] + lx * sin_a + ly * cos_a }
        end

        local cat = rule.target_category
        local target_type = rule.target_type_id
        local level = elem.level.id
        local replacement

        if cat == "wall" then
          local cx = (bbox.min_x + bbox.max_x) / 2
          local cy = (bbox.min_y + bbox.max_y) / 2
          local p1, p2
          if bbox.dx >= bbox.dy then
            p1 = to_world(bbox.min_x, cy)
            p2 = to_world(bbox.max_x, cy)
          else
            p1 = to_world(cx, bbox.min_y)
            p2 = to_world(cx, bbox.max_y)
          end
          replacement = ccad.run("wall_create", {
            start = p1,
            ["end"] = p2,
            height = bbox.dz,
            base_offset = base_z + bbox.min_z,
            level = level,
            type = target_type,
          })
        elseif cat == "column" then
          local cx = (bbox.min_x + bbox.max_x) / 2
          local cy = (bbox.min_y + bbox.max_y) / 2
          replacement = ccad.run("column_create", {
            position = to_world(cx, cy),
            rotation = rot_deg,
            height = bbox.dz,
            level = level,
            type = target_type,
          })
        elseif cat == "beam" then
          local cx = (bbox.min_x + bbox.max_x) / 2
          local cy = (bbox.min_y + bbox.max_y) / 2
          local p1, p2
          if bbox.dx >= bbox.dy then
            p1 = to_world(bbox.min_x, cy)
            p2 = to_world(bbox.max_x, cy)
          else
            p1 = to_world(cx, bbox.min_y)
            p2 = to_world(cx, bbox.max_y)
          end
          replacement = ccad.run("beam_create", {
            start = p1,
            ["end"] = p2,
            top_offset = base_z + bbox.max_z,
            level = level,
            type = target_type,
          })
        elseif cat == "floor" then
          local pts = {
            to_world(bbox.min_x, bbox.min_y),
            to_world(bbox.max_x, bbox.min_y),
            to_world(bbox.max_x, bbox.max_y),
            to_world(bbox.min_x, bbox.max_y),
          }
          replacement = ccad.run("floor_create", {
            boundary = pts,
            offset = base_z + bbox.max_z,
            level = level,
            type = target_type,
          })
        elseif cat == "component" and target_type and target_type ~= ccad.null then
          local cx = (bbox.min_x + bbox.max_x) / 2
          local cy = (bbox.min_y + bbox.max_y) / 2
          replacement = ccad.run("component_place", {
            type = target_type,
            position = to_world(cx, cy),
            rotation = rot_deg,
            base_offset = base_z + bbox.min_z,
            level = level,
          })
        end

        if replacement then
          table.insert(replaced, item.id)
        end
      end
    end

    if args.delete_original ~= false and #replaced > 0 then
      ccad.run("elements_delete", { ids = replaced })
    end

    return {
      converted = #replaced,
      deleted = (args.delete_original ~= false) and #replaced or 0,
    }
  end,
}
