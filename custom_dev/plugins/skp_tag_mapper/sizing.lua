-- Resolve native construction types without editing the project during preview.
local column_outline = require("column_outline")
local openings = require("hosted_openings")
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
        if openings.supports(cat) then
          local w,h = openings.dimensions(t)
          if w and h then row.size = label(mm(w),mm(h)) end
        elseif p.layers then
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
  if cat == "wall" then return mm(b.wall_thickness or math.min(b.dx,b.dy)) end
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

local function matches_column(c, candidate, outline, material)
  local p=candidate.params
  if not p.profile then return false end
  local section=profile(c,p.profile)
  if section.material ~= material or not section.outline or #section.outline.holes > 0 then return false end
  local pts={}
  local angle=math.rad(p.profile_rotation_deg or 0)
  for _,v in ipairs(section.outline.outer) do
    local x,y=v[1],v[2]
    if p.profile_mirror then x=-x end
    table.insert(pts,{x*math.cos(angle)-y*math.sin(angle),x*math.sin(angle)+y*math.cos(angle)})
  end
  return column_outline.key(pts)==outline.key
end

local function column_plan(c,base,rows,box,mode)
  local outline=box.outline
  local geometry=column_outline.describe(outline)
  local kind=({concrete_l="L 形柱",concrete_t="T 形柱",sketch="多边形柱"})[geometry.shape]
  local spec=kind .. " " .. label(mm(box.dx),mm(box.dy))
  if geometry.params then
    spec=spec .. " · 肢厚 " .. label(mm(geometry.params.bw),mm(geometry.params.hf))
  end
  if mode=="type" then return {action="reuse",id=base.id,name=base.name,source=spec} end
  if math.max(box.dx,box.dy)>10 then return {reason="截面超出支持的尺寸范围",source=spec} end
  local material=profile(c,base.params.profile).material
  local function construction(t)
    local p=copy(t.params)
    p.profile_rotation_deg,p.profile_mirror=nil,nil
    return signature(p,"column")
  end
  local params=construction(base)
  local identity=ccad.json.encode(base.info)
  local design=ccad.json.encode({"polygon",outline.key,material,params,identity})
  if c.designs[design] then return c.designs[design] end
  for _,row in ipairs(rows) do
    local candidate=c.types[row.id]
    if construction(candidate)==params and ccad.json.encode(candidate.info)==identity
        and matches_column(c,candidate,outline,material) then
      return {action="reuse",id=row.id,name=row.name,source=spec}
    end
  end
  if material~="concrete" then geometry={shape="sketch",rotation=0} end
  local stem=base.name .. " · SU " .. spec
  local name,n=stem,2
  while c.names[name] do name=stem .. " (" .. n .. ")"; n=n+1 end
  c.names[name]=true
  local plan={action="create",name=name,base=base.id,source=spec,material=material,
    geometry=geometry,outline=outline}
  c.designs[design]=plan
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
  if openings.supports(cat) and rule.size_mode~="type" then
    local width,height=math.max(box.dx,box.dy),box.dz
    if width<0.001 or height<0.001 then return {reason="门窗的外包尺寸无效"} end
    return {su_opening=true,width=width,height=height,source=label(mm(width),mm(height))}
  end
  if openings.supports(cat) then return openings.type_plan(c.types[selected.id],box) end
  if cat=="column" and box.outline then return column_plan(c,c.types[selected.id],rows,box,rule.size_mode) end
  if not box.rectangular and not (cat=="floor" and box.outline) then return {reason="斜向、开洞或非矩形网格，需核对几何"} end
  local a,b = part_size(cat,box)
  if rule.size_mode == "type" then
    return {action="reuse", id=selected.id, name=selected.name, source=label(a,b), target=selected.size}
  end
  local index = tonumber(rule.layer_index)
  if rule.measured_layers and rows and selected.layers then
    -- Preserve finishes where possible. Adjust the thickest structural layer of
    -- the default assembly, falling back to a fitting layer only when necessary.
    local delta = a/1000 - layers_total(selected.layers)
    local best,rank
    for i,layer in ipairs(selected.layers) do
      if layer.thickness+delta >= 0.001 then
        local priority = (layer["function"]=="Structure" and 1 or 0)
        if not best or priority>rank or (priority==rank and layer.thickness>selected.layers[best].thickness) then
          best,rank=i,priority
        end
      end
    end
    index=best
  end
  local key = table.concat({selected.id, a, b or 0, index or 0}, "/")
  if not c.plans[key] then c.plans[key] = plan_type(c, c.types[selected.id], rows, a,b,index) end
  return c.plans[key]
end

function M.materialize(c, plan)
  if plan.id then return plan.id end
  if plan.opening_def then
    plan.id=ccad.run("component_create",{name=plan.name,def=plan.opening_def}).id
    return plan.id
  end
  local patch = plan.patch
  if plan.outline then
    local geometry=plan.geometry
    local args={material=plan.material,shape=geometry.shape,params=geometry.params}
    if geometry.shape=="sketch" then
      args.curves={}
      local points=plan.outline.points
      for i,p in ipairs(points) do
        table.insert(args.curves,{kind="line",start=p,["end"]=points[i % #points+1]})
      end
    end
    local id
    for _,row in ipairs(ccad.run("profiles_list",{material=plan.material,shape=geometry.shape})) do
      local s=profile(c,row.name)
      if geometry.shape=="sketch" then
        if s.outline and #s.outline.holes==0 and column_outline.key(s.outline.outer)==plan.outline.key then id=s.id end
      else
        local fits=true
        for k,v in pairs(geometry.params) do
          if math.abs(s.params[k]-v)>0.000005 then fits=false end
        end
        if fits then id=s.id end
      end
      if id then break end
    end
    patch={profile=id or ccad.run("profile_create",args).id,
      profile_rotation_deg=geometry.rotation,profile_mirror=false}
  elseif plan.material then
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
