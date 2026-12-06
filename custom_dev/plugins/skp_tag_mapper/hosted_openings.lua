local door_symbol = require("door_symbol")
local M = {}

function M.supports(category)
  return category=="door" or category=="window"
end

-- The opening uses the component's own expressions (including localized
-- parameter names). Only direct length parameters can be safely resized.
local function dimension(def, expression)
  for _, p in ipairs(def.params or {}) do
    if p.name == expression and p.kind == "Length" then return p.value, p.name end
  end
  return tonumber(expression)
end

function M.dimensions(t)
  local def = t.params.def
  if not def or not def.opening then return nil end
  local width, wparam = dimension(def, def.opening.width)
  local height, hparam = dimension(def, def.opening.height)
  return width, height, wparam, hparam
end

local function millimeters(m)
  return math.floor(m * 1000 + 0.5)
end

function M.type_plan(base, box)
  local w,h=M.dimensions(base)
  if not w or not h then return {reason="所选类型的洞口尺寸无法读取"} end
  local source=millimeters(math.max(box.dx,box.dy)) .. " × " .. millimeters(box.dz) .. " mm"
  return {action="reuse",id=base.id,name=base.name,source=source,width=w,height=h,
    target=millimeters(w) .. " × " .. millimeters(h) .. " mm"}
end

function M.frame(elem, box)
  local angle = math.rad(elem.params.rotation_deg or 0)
  local cos, sin = math.cos(angle), math.sin(angle)
  local x, y = (box.min_x+box.max_x)/2, (box.min_y+box.max_y)/2
  local pos = elem.params.position
  local ux, uy = cos, sin
  if box.wall_axis==2 or (not box.wall_axis and box.dy > box.dx) then ux, uy = -sin, cos end
  return {x=pos[1]+x*cos-y*sin,y=pos[2]+x*sin+y*cos,ux=ux,uy=uy,
    level=elem.level.id,base=(elem.params.base_offset or 0)+box.min_z}
end

-- Mesh coordinates are attached to the opening's midpoint at sill height.
-- Rotate from the imported instance frame into the host's tangent/normal.
function M.appearance(c,task)
  local e,box,h=task.elem,task.box,task.placement.host
  local frame=M.frame(e,box)
  local angle=math.rad(e.params.rotation_deg or 0)
  local cos=math.cos(angle)*h.ux+math.sin(angle)*h.uy
  local sin=math.sin(angle)*h.ux-math.cos(angle)*h.uy
  local depth=(frame.x-h.x)*(-h.uy)+(frame.y-h.y)*h.ux
  local key=string.format("mesh/%s/%s/%.8f/%.8f/%.8f",task.cat,e.type.id,cos,sin,depth)
  if c.plans[key] then return c.plans[key] end
  local def=task.definition and ccad.json.decode(ccad.json.encode(task.definition)) or ccad.run("type_get",{type=e.type.id}).params.def
  for _,item in ipairs(def.items) do
    local mesh=item.shape.Mesh
    if not mesh then return {reason="此构件含无法转换为宿主坐标的非网格零件"} end
    local cx,cy=(box.min_x+box.max_x)/2,(box.min_y+box.max_y)/2
    for _,v in ipairs(mesh.vertices) do
      local x,y=v[1]-cx,v[2]-cy
      v[1],v[2],v[3]=cos*x-sin*y,sin*x+cos*y+depth,v[3]-box.min_z
    end
  end
  local plan=task.plan
  def.kind=task.cat=="door" and "Door" or "Window"
  def.params=ccad.array()
  def.opening={width=tostring(plan.width),height=tostring(plan.height),sill="0"}
  if task.cat=="door" then door_symbol.apply(e.type.name,def,plan.width) end
  -- Sill height is an instance value. A shared type uses a neutral default.
  local stem=e.type.name .. (task.cat=="door" and " · SU 原门" or " · SU 原窗")
  local name,n=stem,2
  while c.names[name] do
    for _,row in ipairs(c.categories[task.cat]) do
      if row.name==name then
        local prev=c.types[row.id].params.def
        if ccad.json.encode(prev.items)==ccad.json.encode(def.items)
            and ccad.json.encode(prev.opening)==ccad.json.encode(def.opening) then
          plan.action,plan.name,plan.id="reuse",name,row.id
          c.plans[key]=plan
          return plan
        end
      end
    end
    name=stem.." ("..n..")"
    n=n+1
  end
  c.names[name]=true
  plan.action,plan.name,plan.opening_def="create",name,def
  c.plans[key]=plan
  return plan
end

function M.existing_hosts(project_levels)
  local hosts, by_id = {}, {}
  for _, row in ipairs(ccad.run("elements_list",{category="wall"})) do
    local e = ccad.run("element_get",{id=row.id})
    local p = e.params
    if p.location_line=="Centerline" and (p.bulge or 0)==0 and not p.profile and not p.spline
        and not p.attach_top and not p.cross_section and not ccad.run("type_get",{type=e.type.id}).params.curtain then
      local dx,dy = p["end"][1]-p.start[1], p["end"][2]-p.start[2]
      local len = math.sqrt(dx*dx+dy*dy)
      if len > 0 then
        local host = {id=e.id,level=e.level.id,base=project_levels.by_id[e.level.id].elevation+p.base_offset,height=e.derived.height,
          x=p.start[1],y=p.start[2],ux=dx/len,uy=dy/len,length=len,thickness=e.derived.thickness,occupied={},
          level_z=project_levels.by_id[e.level.id].elevation,
          band_ok=not e.pinned and e.group==ccad.null and e.design_option==ccad.null,
          structural=p.structural,room_bounding=p.room_bounding,type_id=e.type.id,phase=e.phase_created.id,demolished=e.phase_demolished}
        table.insert(hosts,host)
        by_id[e.id]=host
      end
    end
  end
  local types = {}
  for _,category in ipairs({"door","window","wallopening"}) do
    for _,row in ipairs(ccad.run("elements_list",{category=category})) do
      local e = ccad.run("element_get",{id=row.id})
      local host = by_id[e.params.host]
      if host then
        local id=e.type.id
        if not types[id] then
          local w,h=M.dimensions(ccad.run("type_get",{type=id}))
          types[id]={w=w,h=h}
        end
        local t=types[id]
        table.insert(host.occupied,{id=e.id,category=category,type_name=e.type.name,offset=e.params.offset,sill=e.params.sill_height,width=t.w,height=t.h})
      end
    end
  end
  return hosts
end

function M.planned_host(task,catalog,project_levels)
  local host = M.frame(task.elem,task.box)
  host.level_z=project_levels.by_id[host.level].elevation
  host.base=host.level_z+host.base
  host.length = task.box.wall_axis==1 and task.box.dx or task.box.wall_axis==2 and task.box.dy or math.max(task.box.dx,task.box.dy)
  host.x,host.y = host.x-host.ux*host.length/2,host.y-host.uy*host.length/2
  host.height = task.box.dz
  local layers = task.plan.patch and task.plan.patch.layers or catalog.types[task.plan.id].params.layers
  host.thickness = 0
  for _,layer in ipairs(layers) do host.thickness=host.thickness+layer.thickness end
  host.band_ok,host.type_plan=true,task.plan
  host.type_id=task.plan.id
  host.structural=task.structural
  host.room_bounding=true
  host.occupied,host.source = {},task.elem.id
  return host
end

-- An imported clear opening can be bounded by a sill wall and a lintel wall
-- spanning the frame. The lower wall becomes the full-height host. The
-- native opening removes the void and the redundant upper wall is merged.
local function existing_gap(task,frame,hosts)
  local bottom,top
  local tolerance=0.00051 -- dimensions of matched types are rounded to millimeters
  for _,h in ipairs(hosts) do
    local cx,cy=h.x+h.ux*h.length/2,h.y+h.uy*h.length/2
    local dx,dy=frame.x-cx,frame.y-cy
    if h.band_ok and not h.reserved and math.abs(h.length-task.plan.width)<=tolerance
        and math.abs(frame.ux*h.uy-frame.uy*h.ux)<0.0001
        and math.abs(dx*h.ux+dy*h.uy)<=tolerance
        and math.abs(dx*h.uy-dy*h.ux)<=h.thickness/2+tolerance then
      if math.abs(h.base+h.height-frame.base)<=tolerance then
        if bottom then return nil end
        bottom=h
      elseif math.abs(h.base-frame.base-task.plan.height)<=tolerance then
        if top then return nil end
        top=h
      end
    end
  end
  if not top or #top.occupied>0 then return nil end
  if not bottom and task.cat=="door" then
    -- Fill only the measured doorway span below the lintel; the door
    -- removes that span again. Refuse overlapping wall segments.
    for _,other in ipairs(hosts) do
      if other~=top and other.base<top.base-tolerance
          and other.base+other.height>frame.base+tolerance then
        local dx,dy=other.x-frame.x,other.y-frame.y
        local along=dx*top.ux+dy*top.uy
        local across=dx*top.uy-dy*top.ux
        local parallel=other.ux*top.ux+other.uy*top.uy
        local far=along+parallel*other.length
        if math.abs(parallel)>0.9999 and math.abs(across)<(top.thickness+other.thickness)/2-tolerance
            and math.min(along,far)<top.length/2-tolerance and math.max(along,far)>-top.length/2+tolerance then
          return nil
        end
      end
    end
    local base=math.min(top.level_z,frame.base)
    return {host=top,gap=true,lower_lintel=true,offset=top.length/2,sill=frame.base-base,
      width=task.plan.width,height=task.plan.height,host_base=base-top.level_z,host_height=top.base+top.height-base}
  end
  if not bottom or #bottom.occupied>0 then return nil end
  if bottom.level~=top.level or bottom.structural~=top.structural or bottom.room_bounding~=top.room_bounding or
      not ((bottom.type_id and bottom.type_id==top.type_id) or (bottom.type_plan and bottom.type_plan==top.type_plan))
      or math.abs(bottom.ux-top.ux)+math.abs(bottom.uy-top.uy)>0.0001 then return nil end
  if bottom.phase~=top.phase or bottom.demolished~=top.demolished
      or math.abs(bottom.thickness-top.thickness)>tolerance then return nil end
  local dx=top.x+top.ux*top.length/2-bottom.x-bottom.ux*bottom.length/2
  local dy=top.y+top.uy*top.length/2-bottom.y-bottom.uy*bottom.length/2
  if math.abs(dx)>tolerance or math.abs(dy)>tolerance then return nil end
  return {host=bottom,upper=top, gap=true, offset=bottom.length/2, sill=frame.base-bottom.base,
    width=task.plan.width,height=task.plan.height, host_height=top.base-bottom.base}
end

function M.place(opening,type_id,category)
  local command=category=="door" and "door_create" or "window_create"
  local h=opening.host
  if not opening.gap then
    return ccad.run(command,{wall=h.id,type=type_id,offset=opening.offset,sill=opening.sill})
  end
  -- The interactive placement command requires 10 mm spare at either jamb.
  -- Provide that margin during placement within this single undo transaction,
  -- then restore the surveyed endpoints around the full-span opening.
  local padding=0.011
  local wall=ccad.run("element_get",{id=h.id}).params
  local a,b=wall.start,wall["end"]
  local top
  if type(wall.top)=="table" and wall.top.Level and not opening.lower_lintel then
    top={Level={level=wall.top.Level.level,offset=wall.top.Level.offset+opening.host_height-h.height}}
  end
  ccad.run("element_set",{id=h.id,params={height=opening.host_height,base_offset=opening.host_base,top=top,
    start={a[1]-padding*h.ux,a[2]-padding*h.uy},
    ["end"]={b[1]+padding*h.ux,b[2]+padding*h.uy}}})
  local placed=ccad.run(command,{wall=h.id,type=type_id,offset=opening.offset+padding,sill=opening.sill})
  ccad.run("element_set",{id=h.id,params={start=a,["end"]=b}})
  ccad.run("element_set",{id=placed.id,params={offset=opening.offset}})
  if opening.upper then
    ccad.run("wall_merge_opening_band",{opening=placed.id,upper=opening.upper.id})
  end
  return placed
end

function M.locate(task, hosts,project_levels)
  local frame=M.frame(task.elem,task.box)
  frame.base=frame.base+project_levels.by_id[frame.level].elevation
  local match
  for _,host in ipairs(hosts) do
    local dx,dy=frame.x-host.x,frame.y-host.y
    local u=dx*host.ux+dy*host.uy
    local distance=math.abs(dx*host.uy-dy*host.ux)
    local sill=frame.base-host.base
    -- An existing opening can already occupy its host's entire measured span.
    local jamb=host.id and host.id==task.previous_host and -0.000001 or 0.01
    if not host.reserved and math.abs(frame.ux*host.ux+frame.uy*host.uy)>=math.cos(math.rad(5))
        and distance <= host.thickness/2 + 0.02 and u-task.plan.width/2 >= jamb
        and u+task.plan.width/2 <= host.length-jamb and sill >= -0.00001
        and sill+task.plan.height <= host.height+0.00001 then
      if match then return nil,"多个宿主墙符合位置条件" end
      match={host=host,offset=u,sill=math.max(0,sill),width=task.plan.width,height=task.plan.height}
    end
  end
  if not match then match=existing_gap(task,frame,hosts) end
  if not match and task.cat=="door" then return nil,"未找到合适的同层宿主墙或门上墙" end
  if not match then return nil,"未找到可容纳此窗的同层直墙或成对的窗下墙、窗上墙" end
  for _,o in ipairs(match.host.occupied) do
    if not o.width or not o.height or
        (math.abs(o.offset-match.offset)<(o.width+match.width)/2-0.00001 and
        math.min(o.sill+o.height,match.sill+match.height)>math.max(o.sill,match.sill)+0.00001) then
      return nil,"宿主墙上的已有或待建洞口与此构件冲突"
    end
  end
  if match.upper then match.upper.reserved=true end
  table.insert(match.host.occupied,match)
  return match
end

-- Only upgrade full-width openings created by this mapper. Native walls and
-- beams sharing the head elevation alone are insufficient evidence.
function M.merge_previous(project_levels)
  local hosts=M.existing_hosts(project_levels)
  local merged,review,grounded=0,0,0
  local tol=0.00051
  for _,lower in ipairs(hosts) do
    for _,o in ipairs(lower.occupied) do
      if lower.band_ok and #lower.occupied==1 and o.category=="door" and o.width
          and o.type_name:find(" · SU 原门",1,true) and math.abs(lower.length-o.width)<=tol
          and math.abs(o.offset-lower.length/2)<=tol and math.abs(o.sill)<=tol and lower.base>lower.level_z+tol then
        local dz=lower.base-lower.level_z
        local wall=ccad.run("element_get",{id=lower.id})
        ccad.run("element_set",{id=lower.id,params={base_offset=0,height=wall.derived.height+dz}})
        ccad.run("element_set",{id=o.id,params={sill_height=o.sill+dz}})
        lower.base,lower.height,o.sill=lower.level_z,lower.height+dz,o.sill+dz
        grounded=grounded+1
      end
      if lower.band_ok and o.width and o.height and (o.type_name:find(" · SU 原窗",1,true)
          or o.type_name:find(" · SU 原门",1,true)) and math.abs(lower.length-o.width)<=tol
          and math.abs(o.offset-lower.length/2)<=tol and math.abs(o.sill+o.height-lower.height)<=tol then
        local candidates={}
        for _,upper in ipairs(hosts) do
          if upper.id~=lower.id and not upper.reserved and upper.level==lower.level
              and math.abs(upper.base-lower.base-lower.height)<=tol
              and math.abs(upper.x-lower.x)<=tol and math.abs(upper.y-lower.y)<=tol
              and math.abs(upper.ux-lower.ux)+math.abs(upper.uy-lower.uy)<0.0001
              and math.abs(upper.length-lower.length)<=tol then table.insert(candidates,upper) end
        end
        if #candidates==1 then
          local upper=candidates[1]
          local ok=pcall(ccad.run,"wall_merge_opening_band",{opening=o.id,upper=upper.id})
          if ok then upper.reserved=true; merged=merged+1 else review=review+1 end
        elseif #candidates>1 then review=review+1 end
      end
    end
  end
  return {merged=merged,review=review,doors_to_level=grounded}
end

return M
