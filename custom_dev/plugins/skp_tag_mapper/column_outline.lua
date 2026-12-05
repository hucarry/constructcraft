-- Reconstruct a single, solid, vertically extruded polygon. Weld cap edges by
-- position across material meshes; triangulation diagonals appear twice.
local M = {}
local scale = 100000 -- Same 0.01 mm weld grid as the SKP reader.
local function snap(x) return math.floor(x * scale + 0.5) end
local function key(p) return p[1] .. "," .. p[2] end
local function cross(a,b,c)
  return (b[1]-a[1])*(c[2]-a[2]) - (b[2]-a[2])*(c[1]-a[1])
end

local function cap_face(cap, face)
  for i,p in ipairs(face) do
    local a,b = key(p),key(face[i % #face + 1])
    if a == b then return false end
    local edge = a < b and a .. "/" .. b or b .. "/" .. a
    local record = cap[edge]
    if not record then cap[edge] = {a,b,count=1}
    elseif record.count == 1 then record.count = 2
    else return false end
  end
  return true
end

local function boundary(cap, points)
  local neighbors, edges = {}, 0
  for _,e in pairs(cap) do
    if e.count == 1 then
      local a,b = e[1],e[2]
      neighbors[a],neighbors[b] = neighbors[a] or {},neighbors[b] or {}
      table.insert(neighbors[a],b)
      table.insert(neighbors[b],a)
      edges = edges + 1
    end
  end
  if edges < 3 or edges > 512 then return nil end
  local start = next(neighbors)
  local prev,cur = nil,start
  local loop = {}
  repeat
    local adjacent = neighbors[cur]
    if #adjacent ~= 2 or #loop >= edges then return nil end
    table.insert(loop,points[cur])
    prev,cur = cur, adjacent[1] ~= prev and adjacent[1] or adjacent[2]
  until cur == start
  if #loop == edges then return loop end
end

local function on_segment(a,b,p)
  return cross(a,b,p) == 0 and (p[1]-a[1])*(p[1]-b[1]) <= 0 and (p[2]-a[2])*(p[2]-b[2]) <= 0
end

local function canonical(loop)
  local corners = {}
  for i,p in ipairs(loop) do
    local a,b = loop[(i-2) % #loop+1],loop[i % #loop+1]
    if not on_segment(a,b,p) then table.insert(corners,p) end
  end
  local n = #corners
  if n < 3 then return nil end
  local area,first = 0,1
  for i,p in ipairs(corners) do
    local q = corners[i % n+1]
    area = area + p[1]*q[2] - p[2]*q[1]
    local f = corners[first]
    if p[1] < f[1] or (p[1] == f[1] and p[2] < f[2]) then first=i end
  end
  if area == 0 then return nil end
  local ordered, tokens = {}, {}
  local step = area > 0 and 1 or -1
  for i=0,n-1 do
    local p = corners[(first-1+i*step)%n+1]
    table.insert(ordered,p)
    table.insert(tokens,key(p))
  end
  return ordered,table.concat(tokens,"/"),math.abs(area)/2
end

local function simple(loop)
  for i,a in ipairs(loop) do
    local b = loop[i % #loop+1]
    for j=i+2,#loop do
      if i ~= 1 or j ~= #loop then
        local c,d = loop[j],loop[j % #loop+1]
        if on_segment(a,b,c) or on_segment(a,b,d) or on_segment(c,d,a) or on_segment(c,d,b)
            or ((cross(a,b,c)>0) ~= (cross(a,b,d)>0) and (cross(c,d,a)>0) ~= (cross(c,d,b)>0)) then return false end
      end
    end
  end
  return true
end

function M.extract(meshes, lo, hi)
  local points, caps, surfaces = {}, {{},{}}, {}
  local cap_area = {0,0}
  local x0,y0=(lo[1]+hi[1])/2,(lo[2]+hi[2])/2
  local height=snap(hi[3]-lo[3])
  -- Bound grid arithmetic for either a wall footprint or a column section.
  if height < 100 or hi[1]-lo[1]>200 or hi[2]-lo[2]>200 then return nil end
  for _,mesh in ipairs(meshes) do
    for _,face in ipairs(mesh.faces) do
      local poly, z, bottom, top = {}, {}, true, true
      for _,idx in ipairs(face) do
        local v=mesh.vertices[idx+1]
        if not v then return nil end
        local p={snap(v[1]-x0),snap(v[2]-y0)}
        points[key(p)]=p
        table.insert(poly,p)
        local h=snap(v[3]-lo[3])
        table.insert(z,h)
        bottom=bottom and h==0
        top=top and h==height
      end
      if #poly < 3 then return nil end
      if top or bottom then
        local k=top and 2 or 1
        if not cap_face(caps[k],poly) then return nil end
        local area=0
        for i=2,#poly-1 do area=area+cross(poly[1],poly[i],poly[i+1]) end
        cap_area[k]=cap_area[k]+math.abs(area)/2
      else
        table.insert(surfaces,{p=poly,z=z})
      end
    end
  end
  local lower,upper=boundary(caps[1],points),boundary(caps[2],points)
  if not lower or not upper then return nil end
  local loop,id,area=canonical(lower)
  local _,upper_id=canonical(upper)
  if not loop or id~=upper_id or not simple(loop) then return nil end
  if math.abs(cap_area[1]-area)>1 or math.abs(cap_area[2]-area)>1 then return nil end
  -- Every side face must lie on one perimeter segment. Check its projected
  -- vertical area so a stepped, tapered or open mesh stays in review.
  local cover={}
  for _,surface in ipairs(surfaces) do
    local matched=false
    for i,a in ipairs(loop) do
      local b=loop[i % #loop+1]
      local fits=true
      for _,p in ipairs(surface.p) do
        if not on_segment(a,b,p) then fits=false; break end
      end
      if fits then
        local axis=math.abs(a[1]-b[1])>=math.abs(a[2]-b[2]) and 1 or 2
        local sum=0
        for j,p in ipairs(surface.p) do
          local k=j % #surface.p+1
          sum=sum+(p[axis]-a[axis])*surface.z[k]-(surface.p[k][axis]-a[axis])*surface.z[j]
        end
        cover[i]=(cover[i] or 0)+math.abs(sum)/2
        matched=true
        break
      end
    end
    if not matched then return nil end
  end
  for i,p in ipairs(loop) do
    local q=loop[i % #loop+1]
    local expected=height*math.max(math.abs(q[1]-p[1]),math.abs(q[2]-p[2]))
    if math.abs((cover[i] or 0)-expected)>1 then return nil end
  end
  local outline={}
  for _,p in ipairs(loop) do table.insert(outline,{p[1]/scale,p[2]/scale}) end
  return {points=outline,key=id}
end

-- Compare the full centered perimeter in a type's local coordinates.
function M.key(points)
  local snapped={}
  for _,p in ipairs(points) do table.insert(snapped,{snap(p[1]),snap(p[2])}) end
  local _,id=canonical(snapped)
  return id
end

-- Try the four section orientations. A non-centered T stem or another
-- polygon keeps its exact sketch rather than being forced into a template.
function M.describe(outline)
  local pts=outline.points
  for turn=0,3 do
    local xs,ys={},{}
    for _,p in ipairs(pts) do xs[snap(p[1])]=true; ys[snap(p[2])]=true end
    local function sorted(values)
      local result={}
      for v in pairs(values) do table.insert(result,v/scale) end
      table.sort(result)
      return result
    end
    local x,y=sorted(xs),sorted(ys)
    local is_l=#pts==6 and #x==3
    local is_t=#pts==8 and #x==4 and math.abs(x[2]+x[3])<1/scale
    if #y==3 and (is_l or is_t) then
      local left,right=is_l and x[1] or x[2],is_l and x[2] or x[3]
      local last=x[#x]
      local template={{left,y[1]},{right,y[1]},{right,y[2]},{last,y[2]},
        {last,y[3]},{x[1],y[3]}}
      if is_t then
        table.insert(template,{x[1],y[2]})
        table.insert(template,{left,y[2]})
      end
      if M.key(template)==M.key(pts) then
        return {shape=is_l and "concrete_l" or "concrete_t", rotation=turn*90,
          params={h=y[3]-y[1],bf=last-x[1],hf=y[3]-y[2],bw=right-left}}
      end
    end
    local next_pts={}
    for _,p in ipairs(pts) do table.insert(next_pts,{p[2],-p[1]}) end
    pts=next_pts
  end
  return {shape="sketch",rotation=0}
end

return M
