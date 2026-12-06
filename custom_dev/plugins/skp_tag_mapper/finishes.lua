-- Net area of a horizontal or vertical planar finish and centreline length of skirting.
local measure = require("measure")
local segments = require("wall_segments")
local M = {labels={ceiling_finish="吊顶",floor_finish="地面面层",wall_finish="墙面饰面",skirting="踢脚线"}}
local EPS = 1e-6

-- Vector area by a triangle fan about the first vertex. Signed terms also handle concave faces.
local function face_vector(mesh, face)
  local origin=mesh.vertices[face[1]+1]
  local x,y,z=0,0,0
  for i=2,#face-1 do
    local a,b=mesh.vertices[face[i]+1],mesh.vertices[face[i+1]+1]
    local ax,ay,az=a[1]-origin[1],a[2]-origin[2],a[3]-origin[3]
    local bx,by,bz=b[1]-origin[1],b[2]-origin[2],b[3]-origin[3]
    x,y,z=x+ay*bz-az*by,y+az*bx-ax*bz,z+ax*by-ay*bx
  end
  return x/2,y/2,z/2
end

local function geometry(def)
  local meshes,faces,axes={},{},{}
  for _,item in ipairs(def.items) do
    local mesh=item.shape.Mesh
    if not mesh or item.void or item.plan_only then return end
    meshes[#meshes+1]=mesh
    for _,face in ipairs(mesh.faces) do
      local x,y,z=face_vector(mesh,face)
      local area=math.sqrt(x*x+y*y+z*z)
      if area>1e-12 then
        local nx,ny,nz=x/area,y/area,z/area
        faces[#faces+1]={nx=nx,ny=ny,nz=nz,area=area,p=mesh.vertices[face[1]+1]}
        if math.abs(nz)<EPS then
          if nx < -EPS or (math.abs(nx)<=EPS and ny<0) then nx,ny=-nx,-ny end
          local key=string.format("%d/%d",math.floor(nx*1e5+0.5),math.floor(ny*1e5+0.5))
          local axis=axes[key] or {x=nx,y=ny,area=0}
          axis.area=axis.area+area
          axes[key]=axis
        end
      end
    end
  end
  local dominant
  for _,axis in pairs(axes) do if not dominant or axis.area>dominant.area then dominant=axis end end
  return meshes,faces,dominant
end

local function planar(meshes,faces,x,y,z)
  local function offset(v) return x*v[1]+y*v[2]+z*v[3] end
  local lo,hi=math.huge,-math.huge
  for _,mesh in ipairs(meshes) do
    for _,v in ipairs(mesh.vertices) do local d=offset(v); lo=math.min(lo,d); hi=math.max(hi,d) end
  end
  local low,high=0,0
  for _,f in ipairs(faces) do
    local dot=math.abs(x*f.nx+y*f.ny+z*f.nz)
    if dot>1-EPS then
      local d=offset(f.p)
      if math.abs(d-lo)<EPS then low=low+f.area
      elseif math.abs(d-hi)<EPS then high=high+f.area
      else return nil,"存在中间面或多层面，请按面层分组" end
    elseif dot>EPS then return nil,"存在斜面或曲面，请核对计量方向" end
  end
  if low<=0 then return nil,"缺少可测量的主面" end
  if hi-lo>=EPS and math.abs(low-high)>math.max(EPS,low*1e-6) then return nil,"两侧净面积不一致" end
  return low
end

local function length(meshes,axis)
  if not axis then return nil,"需要具有截面的水平踢脚线实体" end
  local items={}
  for i,mesh in ipairs(meshes) do
    local vertices={}
    for j,v in ipairs(mesh.vertices) do
      vertices[j]={-axis.y*v[1]+axis.x*v[2],axis.x*v[1]+axis.y*v[2],v[3]}
    end
    items[i]={shape={Mesh={vertices=vertices,faces=mesh.faces}}}
  end
  local b=measure({items=items})
  if b and b.rectangular then return math.max(b.dx,b.dy) end
  local parts=b and b.outline and segments(b)
  if not parts then return nil,"需要直段或可分解的正交等高踢脚线，请按直段分组" end
  local total=0
  for _,part in ipairs(parts) do total=total+(part.wall_axis==1 and part.dx or part.dy) end
  return total
end

local function quantity(kind,def)
  local meshes,faces,axis=geometry(def)
  if not meshes or #faces==0 then return nil,"需要有效的饰面网格" end
  if kind=="skirting" then return length(meshes,axis) end
  if kind=="wall_finish" then
    if not axis then return nil,"缺少竖直墙面" end
    return planar(meshes,faces,axis.x,axis.y,0)
  end
  return planar(meshes,faces,0,0,1)
end

local function rounded(value) return math.floor(value*1000000+0.5)/1000000 end

function M.report()
  local result={totals={},items=ccad.array(),review=ccad.array()}
  local cache={}
  for _,id in ipairs(ccad.data.list().elements) do
    local info=ccad.data.get(id)
    local kind=info.finish
    if M.labels[kind] then
      local e=ccad.run("element_get",{id=id})
      local key=kind.."/"..e.type.id
      if not cache[key] then
        local def=ccad.run("type_get",{type=e.type.id}).params.def
        cache[key]=table.pack(quantity(kind,def))
      end
      local value,reason=table.unpack(cache[key],1,2)
      local row={id=id,category=M.labels[kind],level=e.level.name,name=e.type.name}
      if not value then
        row.reason=reason
        table.insert(result.review,row)
      else
        local unit=kind=="skirting" and "m" or "m²"
        row.unit,row.quantity=unit,rounded(value)
        table.insert(result.items,row)
        local total=result.totals[kind] or {category=row.category,unit=unit,count=0,quantity=0}
        total.count,total.quantity=total.count+1,total.quantity+value
        result.totals[kind]=total
      end
    end
  end
  for _,total in pairs(result.totals) do total.quantity=rounded(total.quantity) end
  return result
end
return M
