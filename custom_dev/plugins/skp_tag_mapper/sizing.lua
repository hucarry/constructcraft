-- Resolve native construction types without editing the project during preview.
local M = {}

local function mm(value)
  return math.floor(value * 1000 + 0.5)
end

local function copy(value)
  return ccad.json.decode(ccad.json.encode(value))
end

local function label(a, b)
  return (b and (a .. " × " .. b) or tostring(a)) .. " mm"
end

local function layers_total(layers)
  local total = 0
  for _, layer in ipairs(layers) do total = total + layer.thickness end
  return total
end

function M.catalog()
  return {categories={}, types={}, profiles={}, plans={}, designs={}, names={}}
end

local function profile(c, name)
  if not c.profiles[name] then c.profiles[name] = ccad.run("profile_get", {profile=name}) end
  return c.profiles[name]
end

function M.types(c, cat)
  if not c.categories[cat] then
    local rows = ccad.run("types_list", {category=cat})
    for _, row in ipairs(rows) do
      c.names[row.name] = true
      if cat ~= "component" then
        local t = ccad.run("type_get", {type=row.id})
        c.types[row.id] = t
        local p = t.params
        if p.layers then
          row.layers = p.layers
          row.size = label(mm(layers_total(p.layers)))
        elseif p.profile then
          local section = profile(c, p.profile)
          if section.shape == "rect" then row.size = label(mm(section.params.b), mm(section.params.h)) end
        end
      end
    end
    c.categories[cat] = rows
  end
  return c.categories[cat]
end

local function part_size(cat, b)
  if cat == "wall" then return mm(math.min(b.dx,b.dy)) end
  if cat == "floor" then return mm(b.dz) end
  if cat == "column" then return mm(b.dx), mm(b.dy) end
  return mm(math.min(b.dx,b.dy)), mm(b.dz)
end

local function rect(c, t)
  local p = t.params
  if not p.profile or (p.profile_rotation_deg or 0) ~= 0 then return nil end
  local s = profile(c, p.profile)
  if s.shape == "rect" and (s.params.chamfer or 0) == 0 then return s end
end

-- All non-dimensional type parameters must agree, including layer materials,
-- functions, order and extents. Structural material comes from the profile.
local function signature(params, category)
  local p = copy(params)
  if category == "column" or category == "beam" then
    p.width, p.height, p.section, p.profile = nil, nil, nil, nil
  end
  return ccad.json.encode(p)
end

local function layer_patch(base, thickness, index)
  local layers = copy(base.params.layers)
  local difference = thickness / 1000 - layers_total(layers)
  if math.abs(difference) < 0.0005 then return {layers=layers} end
  if not index and #layers == 1 then index = 1 end
  local adjust = index and layers[index]
  if not adjust then return nil, "请选择调整厚度的构造层" end
  adjust.thickness = math.floor((adjust.thickness + difference) * 1e9 + 0.5) / 1e9
  if adjust.thickness < 0.001 then return nil, "其余构造层已占满实测厚度" end
  return {layers=layers}
end

local function plan_type(c, base, rows, a, b, index)
  local spec = label(a, b)
  local p = copy(base.params)
  local patch, material
  if p.layers then
    if p.curtain then return {reason="幕墙构造需要人工核对", source=spec} end
    local reason
    patch, reason = layer_patch(base, a, index)
    if not patch then return {reason=reason, source=spec} end
    p.layers = patch.layers
  else
    local section = rect(c, base)
    if not section then return {reason="基础截面并非未旋转的实心矩形", source=spec} end
    material = section.material
  end
  local target = signature(p, base.category)
  local design_key = ccad.json.encode({base.category, target, base.info, material or "", a, b or 0})
  if c.designs[design_key] then return c.designs[design_key] end
  for _, row in ipairs(rows) do
    local candidate = c.types[row.id]
    local fits = signature(candidate.params, base.category) == target
    if fits and material then
      local s = rect(c, candidate)
      fits = s and s.material == material and mm(s.params.b) == a and mm(s.params.h) == b
    end
    if fits and (candidate.id == base.id or ccad.json.encode(candidate.info) == ccad.json.encode(base.info)) then
      return {action="reuse", id=row.id, name=row.name, source=spec}
    end
  end
  local stem = base.name .. " · SU " .. spec
  local name, suffix = stem, 2
  while c.names[name] do
    name = stem .. " (" .. suffix .. ")"
    suffix = suffix + 1
  end
  c.names[name] = true
  local plan = {action="create", name=name, base=base.id, patch=patch, material=material, a=a, b=b, source=spec}
  c.designs[design_key] = plan
  return plan
end

function M.resolve(c, rule, box)
  local cat = rule.target_category
  local rows = M.types(c, cat)
  local selected
  for _, row in ipairs(rows) do
    if row.id == rule.target_type_id or ((not rule.target_type_id or rule.target_type_id == ccad.null)
        and row.default and cat ~= "component") then selected = row; break end
  end
  if not selected then return {reason="请选择有效的基础类型"} end
  if not box then return {reason="缺少可测量的网格"} end
  if cat == "component" then return {action="reuse", id=selected.id, name=selected.name} end
  if not box.rectangular then return {reason="斜向、开洞或非矩形网格，需核对几何"} end
  local a,b = part_size(cat,box)
  if rule.size_mode == "type" then
    return {action="reuse", id=selected.id, name=selected.name, source=label(a,b), target=selected.size}
  end
  local index = tonumber(rule.layer_index)
  local key = table.concat({selected.id, a, b or 0, index or 0}, "/")
  if not c.plans[key] then c.plans[key] = plan_type(c, c.types[selected.id], rows, a,b,index) end
  return c.plans[key]
end

function M.materialize(c, plan)
  if plan.id then return plan.id end
  local patch = plan.patch
  if plan.material then
    local profile_id
    for _, s in ipairs(ccad.run("profiles_list", {shape="rect", material=plan.material})) do
      local details = profile(c, s.name)
      if (details.params.chamfer or 0) == 0 and mm(details.params.b) == plan.a and mm(details.params.h) == plan.b then
        profile_id = s.id
        break
      end
    end
    if not profile_id then
      profile_id = ccad.run("profile_create", {material=plan.material, shape="rect",
        params={b=plan.a/1000, h=plan.b/1000}}).id
    end
    patch = {profile=profile_id}
  end
  plan.id = ccad.run("type_duplicate", {type=plan.base, name=plan.name}).id
  ccad.run("type_set", {type=plan.id, params=patch})
  return plan.id
end

return M
