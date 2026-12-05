-- Inset both faces of a uniform orthogonal wall by half its thickness.
-- At the correct thickness the perimeter traces each centerline twice,
-- in opposite directions. Terminal caps collapse to single points.
local partition = require("wall_partition")
local function runs(points, thickness)
  local half = thickness / 2
  local centers = {}
  for i,p in ipairs(points) do
    local a = points[(i-2) % #points+1]
    local b = points[i % #points+1]
    local function sign(x) return x == 0 and 0 or (x > 0 and 1 or -1) end
    centers[i] = {
      p[1]-half*(sign(p[2]-a[2])+sign(b[2]-p[2])),
      p[2]+half*(sign(p[1]-a[1])+sign(b[1]-p[1])),
    }
  end
  local lines, caps = {}, {}
  local function point_key(x,y) return string.format("%.1f/%.1f",x,y) end
  for i,p in ipairs(centers) do
    local j = i % #centers+1
    local q = centers[j]
    local axis = points[i][1] == points[j][1] and 2 or 1
    local start, stop = p[axis], q[axis]
    if (stop-start)*(points[j][axis]-points[i][axis]) < 0 then return nil end
    if start == stop then
      local key=point_key(p[1],p[2])
      if caps[key] then return nil end
      caps[key]=true
    else
      local fixed=p[3-axis]
      local key=axis.."/"..string.format("%.1f",fixed)
      local line=lines[key] or {axis=axis,fixed=fixed,events={}}
      lines[key]=line
      local direction=start<stop and 1 or -1
      for _,event in ipairs({{math.min(start,stop),1},{math.max(start,stop),-1}}) do
        local counts=line.events[event[1]] or {0,0}
        counts[1]=counts[1]+event[2]
        counts[2]=counts[2]+direction*event[2]
        line.events[event[1]]=counts
      end
    end
  end
  local segments={}
  for _,line in pairs(lines) do
    local positions={}
    for v in pairs(line.events) do table.insert(positions,v) end
    table.sort(positions)
    local count,balance,first=0,0,nil
    for _,v in ipairs(positions) do
      local delta=line.events[v]
      count=count+delta[1]
      balance=balance+delta[2]
      if balance~=0 or (count~=0 and count~=2) then return nil end
      if count==2 and not first then first=v end
      if count==0 and first then
        local function extend(coord,sign)
          local x,y=coord,line.fixed
          if line.axis==2 then x,y=y,x end
          local key=point_key(x,y)
          if caps[key] then caps[key]=nil; return coord+sign*half end
          return coord
        end
        table.insert(segments,{axis=line.axis, fixed=line.fixed, start=extend(first,-1), stop=extend(v,1)})
        first=nil
      end
    end
  end
  if next(caps) or #segments<2 then return nil end
  table.sort(segments,function(a,b)
    if a.axis~=b.axis then return a.axis<b.axis end
    if a.fixed~=b.fixed then return a.fixed<b.fixed end
    return a.start<b.start
  end)
  return segments
end

return function(box)
  local points, candidates={},{}
  -- Work in the same 0.01 mm grid as the mesh weld. Doubled coordinates
  -- are unnecessary because half a grid unit is exactly representable.
  for _,v in ipairs(box.outline.points) do
    table.insert(points,{math.floor(v[1]*100000+0.5),math.floor(v[2]*100000+0.5)})
  end
  for i,p in ipairs(points) do
    local q=points[i % #points+1]
    local dx,dy=q[1]-p[1],q[2]-p[2]
    if dx~=0 and dy~=0 then return nil end
    candidates[math.abs(dx)+math.abs(dy)]=true
  end
  local cx,cy=(box.min_x+box.max_x)/2,(box.min_y+box.max_y)/2
  local result
  for thickness in pairs(candidates) do
    local segments=runs(points,thickness)
    if segments then
      if result then return nil end
      result={}
      for _,s in ipairs(segments) do
        local x1,x2=s.start/100000,s.stop/100000
        local y1,y2=(s.fixed-thickness/2)/100000,(s.fixed+thickness/2)/100000
        if s.axis==2 then x1,y1,x2,y2=y1,x1,y2,x2 end
        table.insert(result,{min_x=cx+x1,max_x=cx+x2,min_y=cy+y1,max_y=cy+y2,
          min_z=box.min_z,max_z=box.max_z,dx=x2-x1,dy=y2-y1,dz=box.dz,
          wall_axis=s.axis,wall_thickness=thickness/100000,rectangular=true})
      end
    end
  end
  return result or partition(points,box)
end
