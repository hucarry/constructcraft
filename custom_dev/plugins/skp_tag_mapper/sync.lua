-- Version 1 of the manual SketchUp selection exchange. All model writes are made by
-- one plugin edit command; engine rollback includes the pairing and every created type.
local measure = require("measure")
local sizing = require("sizing")
local openings = require("hosted_openings")
local segments = require("wall_segments")
local levels = require("levels")
local finishes = require("finishes")
local encode = ccad.json.encode
local supported = {wall=true, column=true, floor=true, beam=true, door=true, window=true}
local interior={furniture="Furniture",casework="Casework",plumbing="Plumbing",lighting="Lighting",electrical="Electrical",generic="Generic"}
for kind in pairs(finishes.labels) do interior[kind]="Generic" end

local function check(ok, message)
  if not ok then error(message, 0) end
end

local function finite(n)
  return type(n)=="number" and math.abs(n)<1e8
end

local function path_ok(path)
  return type(path)=="string" and #path<=512 and path:match("^%d[%d%.]*$")
    and not path:find("..",1,true) and path:sub(-1)~="."
end

local function validate(p)
  check(type(p)=="table" and p.version==1 and p.units=="m","需要版本 1、以米为单位的联动文件")
  check(type(p.model)=="string" and #p.model>0 and #p.model<=100,"来源模型标识无效")
  check(math.type(p.revision)=="integer" and p.revision>0,"同步批次无效")
  check(type(p.items)=="table" and type(p.removed)=="table" and #p.items+#p.removed<=2000,"请分批发送，单批最多 2000 个构件")
  local keys, total = {},0
  local function unique(key)
    check(path_ok(key) and not keys[key],"实例路径无效或重复")
    keys[key]=true
  end
  for _,row in ipairs(p.items) do
    unique(row.path)
    check((supported[row.kind] or interior[row.kind]) and type(row.name)=="string" and type(row.tag)=="string","类别或名称无效")
    if interior[row.kind] then
      check(type(row.shape_id)=="string" and #row.shape_id==64 and row.shape_id:match("^%x+$"),"构件几何标识无效")
    end
    check(type(row.digest)=="string" and #row.digest==64 and row.digest:match("^%x+$"),"缺少有效的构件版本")
    check(type(row.position)=="table" and #row.position==3 and finite(row.rotation),"实例变换无效")
    for _,v in ipairs(row.position) do check(finite(v),"实例位置无效") end
    check(type(row.pieces)=="table","缺少构件网格")
    for _,mesh in ipairs(row.pieces) do
      check(type(mesh.vertices)=="table" and type(mesh.faces)=="table","无效网格")
      if mesh.color then
        check(type(mesh.color)=="table" and #mesh.color==3,"网格颜色无效")
        for _,value in ipairs(mesh.color) do check(math.type(value)=="integer" and value>=0 and value<=255,"网格颜色无效") end
      end
      total=total+#mesh.vertices
      check(total<=150000,"选区网格过大")
      for _,v in ipairs(mesh.vertices) do
        check(type(v)=="table" and #v==3 and finite(v[1]) and finite(v[2]) and finite(v[3]),"网格顶点无效")
      end
      for _,f in ipairs(mesh.faces) do
        check(type(f)=="table" and #f>=3 and #f<=4096,"网格面无效")
        for _,i in ipairs(f) do check(math.type(i)=="integer" and i>=0 and i<#mesh.vertices,"网格索引无效") end
      end
    end
  end
  for _,key in ipairs(p.removed) do unique(key) end
  return keys
end

-- Snapshot just the geometry, type and constraints that a subsequent update could change.
local fields = {
  component={"position","rotation_deg","base_offset"},
  wall={"start","end","height","base_offset","top","bulge","profile","spline","attach_top","location_line","cross_section"},
  beam={"start","end","top_offset","end_offset","bulge"},
  column={"position","rotation_deg","height","base_offset","top"},
  floor={"boundary","height_offset","openings","sketch"},
  door={"host","offset","sill_height"},window={"host","offset","sill_height"}
}
local function snapshot(e)
  local state={level=e.level.id,type=e.type.id}
  for _,field in ipairs(fields[e.category] or {}) do state[field]=e.params[field] end
  if e.derived then
    state.thickness=e.derived.thickness
    state.height=e.derived.height
  end
  return encode(state)
end

local function task_for(row, project)
  local items=ccad.array()
  for i,mesh in ipairs(row.pieces) do
    local part={name="Mesh "..i,shape={Mesh={vertices=mesh.vertices,faces=mesh.faces}}}
    if interior[row.kind] and mesh.color then
      part.material=string.format("SU RGB %02X%02X%02X",table.unpack(mesh.color))
    end
    table.insert(items,part)
  end
  local def={items=items}
  local b
  if interior[row.kind] then
    local min_z=math.huge
    for _,mesh in ipairs(row.pieces) do
      for _,v in ipairs(mesh.vertices) do min_z=math.min(min_z,v[3]) end
    end
    if min_z~=math.huge then b={min_z=min_z} end
  else b=measure(def) end
  if not b then return nil,"没有可测量的几何" end
  local base=row.position[3]+b.min_z
  local best
  for _,level in ipairs(project.levels) do
    if level.elevation<=base+0.001 and (not best or level.elevation>best.elevation) then best=level end
  end
  if not best then
    for _,level in ipairs(project.levels) do if not best or level.elevation<best.elevation then best=level end end
  end
  if not best then return nil,"项目没有标高" end
  local e={id=row.path,type={id=row.path,name=row.name},level={id=best.id},
    params={position={row.position[1],row.position[2]},base_offset=row.position[3]-best.elevation,rotation_deg=row.rotation}}
  return {cat=row.kind,elem=e,box=b,definition=def,structural=row.tag:sub(1,2)=="S-"}
end

local function geometry(task,b)
  local e,cat=task.elem,task.cat
  local frame=openings.frame(e,b)
  local half=(b.wall_axis==1 and b.dx or b.wall_axis==2 and b.dy or math.max(b.dx,b.dy))/2
  local begin={frame.x-half*frame.ux,frame.y-half*frame.uy}
  local finish={frame.x+half*frame.ux,frame.y+half*frame.uy}
  if cat=="wall" then return {start=begin,["end"]=finish,height=b.dz,base_offset=frame.base} end
  if cat=="beam" then return {start=begin,["end"]=finish,top_offset=frame.base+b.dz} end
  if cat=="column" then return {position={frame.x,frame.y},rotation_deg=e.params.rotation_deg,height=b.dz,base_offset=frame.base} end
  local polygon=b.outline and b.outline.points or {{-b.dx/2,-b.dy/2},{b.dx/2,-b.dy/2},{b.dx/2,b.dy/2},{-b.dx/2,b.dy/2}}
  local angle=math.rad(e.params.rotation_deg)
  local boundary=ccad.array()
  for _,p in ipairs(polygon) do table.insert(boundary,{
    frame.x+p[1]*math.cos(angle)-p[2]*math.sin(angle),frame.y+p[1]*math.sin(angle)+p[2]*math.cos(angle)}) end
  return {boundary=boundary,height_offset=frame.base+b.dz}
end

local function make_plan(row, old, ctx)
  local task,reason=task_for(row,ctx.project)
  if not task then return nil,reason end
  local cat,b=task.cat,task.box
  if interior[cat] then
    if old and not interior[old.kind] then return nil,"已关联到建筑构件，请先核对类别" end
    task.definition.kind=interior[cat]
    local pos=task.elem.params
    return {{cat="component",shape_id=row.shape_id,name=row.name,definition=task.definition,
      level=task.elem.level.id,id=old and old.ids[1],
      params={position=pos.position,rotation_deg=pos.rotation_deg,base_offset=pos.base_offset}}}
  end
  local parts={b}
  if cat=="wall" and b.outline then parts=segments(b) end
  if not parts then return nil,"墙轮廓需人工核对" end
  if old and (#old.ids~=#parts or old.kind~=cat) then return nil,"构件类别或分段拓扑改变，请人工核对" end
  local planned={}
  for i,part in ipairs(parts) do
    -- Segment order is stable for unchanged topology. A multi-segment edit can reorder
    -- otherwise indistinguishable hosts. Require review instead of guessing identity.
    if old and #parts>1 then return nil,"多段墙几何变化，请核对分段对应关系" end
    local rule={target_category=cat,measured_layers=true}
    local plan=sizing.resolve(ctx.catalog,rule,part)
    if plan.reason then return nil,plan.reason end
    local item={type_plan=plan,level=task.elem.level.id,cat=cat,structural=task.structural,id=old and old.ids[i]}
    if openings.supports(cat) then
      task.plan=plan
      task.previous_host=item.id and ctx.current[item.id].params.host
      local placement,why=openings.locate(task,ctx.hosts,ctx.project)
      if not placement then return nil,why end
      if placement.gap and (item.id or not placement.host.new_source or (placement.upper and not placement.upper.new_source)) then
        return nil,"已有分段墙承载独立数据，请先核对宿主墙"
      end
      if item.id and ctx.current[item.id].params.host~=placement.host.id then return nil,"门窗宿主已变化" end
      task.placement=placement
      item.type_plan=openings.appearance(ctx.catalog,task)
      if item.type_plan.reason then return nil,item.type_plan.reason end
      item.opening=placement
    else
      item.params=geometry(task,part)
      if cat=="wall" then
        local h=openings.planned_host({elem=task.elem,box=part,plan=plan},ctx.catalog,ctx.project)
        h.id=item.id
        h.new_source=not item.id
        if item.id then
          for j,host in ipairs(ctx.hosts) do
            if host.id==item.id then h.occupied=host.occupied; table.remove(ctx.hosts,j); break end
          end
        end
        for _,o in ipairs(h.occupied) do
          if not o.width or not o.height or o.offset-o.width/2<0 or o.offset+o.width/2>h.length
            or o.sill+o.height>h.height+0.00001 then return nil,"墙尺寸会截断已有洞口" end
        end
        item.host=h
        table.insert(ctx.hosts,h)
      end
    end
    table.insert(planned,item)
  end
  return planned
end

local function interior_type(item,catalog)
  local cache=catalog.interiors
  if not cache then
    cache={by_name={},by_shape={},materials={}}
    for _,mat in ipairs(ccad.run("materials_list",{})) do cache.materials[mat.name]=true end
    for _,row in ipairs(ccad.run("types_list",{category="component"})) do cache.by_name[row.name]=row.id end
    catalog.interiors=cache
  end
  local key=item.shape_id
  if cache.by_shape[key] then return cache.by_shape[key] end
  local stem=(item.name~="" and item.name or item.definition.kind).." · SU "..key:sub(1,12)
  local name,n=stem,1
  while cache.by_name[name] do
    local id=cache.by_name[name]
    local d=ccad.run("type_get",{type=id}).params.def
    if d and d.kind==item.definition.kind and #d.items==#item.definition.items then
      local same=true
      for i,part in ipairs(d.items) do
        local desired=item.definition.items[i]
        if encode(part.shape)~=encode(desired.shape) or part.material~=(desired.material or "") then same=false; break end
      end
      if same then cache.by_shape[key]=id; return id end
    end
    n=n+1; name=stem.." ("..n..")"
  end
  for _,part in ipairs(item.definition.items) do
    if part.material and not cache.materials[part.material] then
      local rgb=part.material:match("(%x%x%x%x%x%x)$")
      local color={tonumber(rgb:sub(1,2),16),tonumber(rgb:sub(3,4),16),tonumber(rgb:sub(5,6),16)}
      ccad.run("material_create",{name=part.material,color=color})
      cache.materials[part.material]=true
    end
  end
  local id=ccad.run("component_create",{name=name,def=item.definition}).id
  cache.by_name[name],cache.by_shape[key]=id,id
  return id
end

local function write_part(item, catalog)
  local typ=item.definition and interior_type(item,catalog) or sizing.materialize(catalog,item.type_plan)
  local p=item.params
  if item.opening then
    local o=item.opening
    if not item.id then return openings.place(o,typ,item.cat).id end
    p={offset=o.offset,sill_height=o.sill}
  end
  if item.id then
    ccad.run("element_set",{id=item.id,type=typ,level=not item.opening and item.level or nil,params=p})
  else
    local args=ccad.json.decode(encode(p))
    args.type,args.level=typ,item.level
    if item.cat=="wall" or item.cat=="floor" or item.cat=="column" then args.structural=item.structural end
    if item.cat=="floor" then args.offset,args.height_offset=p.height_offset,nil end
    if item.cat=="column" then args.rotation,args.rotation_deg=p.rotation_deg,nil; args.base_offset=nil end
    if item.cat=="component" then
      args.rotation,args.rotation_deg=p.rotation_deg,nil
      item.id=ccad.run("component_place",args).id
    else item.id=ccad.run(item.cat.."_create",args).id end
    if item.cat=="column" or item.cat=="wall" then
      ccad.run("element_set",{id=item.id,params={base_offset=p.base_offset,height=p.height,top="Unconnected"}})
    end
  end
  if item.host then item.host.id=item.id end
  return item.id
end

local function exchange(p,apply,allow_copy)
  local incoming=validate(p)
  local data=ccad.data.get(nil)
  if type(data)~="table" then data={} end
  local state=data.sync or {model=p.model,paths={}}
  check(state.model==p.model,"此项目已关联另一个 SU 模型")
  local ctx={catalog=sizing.catalog(),project=levels.project(),current={}}
  ctx.hosts=openings.existing_hosts(ctx.project)
  local result={create=0,update=0,delete=0,unchanged=0,review=ccad.array(),applied=false}
  local queue,removed,seen_leaf={},{},{}
  for path,stored in pairs(state.paths) do
    if not stored.deleted and not incoming[path] then seen_leaf[path:match("%d+$")]=true end
  end
  local function review(path,reason) table.insert(result.review,{path=path,reason=reason}) end
  local function inspect(path, digest, deleting)
    local old=state.paths[path]
    if old and (p.revision<old.rev or p.revision==old.rev and digest~=old.digest) then
      review(path,"批次早于已应用版本，或同一批次内容不同"); return
    end
    if old and not old.deleted then
      for i,id in ipairs(old.ids) do
        local ok,e=pcall(ccad.run,"element_get",{id=id})
        local mark=ok and ccad.data.get(id)
        local category=interior[old.kind] and "component" or old.kind
        if not ok or e.category~=category or type(mark)~="table" or
          (mark.source_path~=path and mark.upper_source~=path) then review(path,"CC 对应构件已删除或替换"); return end
        if old.digest~=digest and (mark.upper_source or mark.lintel_source) then
          review(path,"此墙段与门窗共用宿主，修改或删除前请核对洞口与宿主"); return
        end
        ctx.current[id]=e
        if old.digest~=digest and (e.pinned or snapshot(e)~=old.base[i]) then review(path,"CC 构件也已编辑或固定"); return end
      end
    end
    if old and old.digest==digest or deleting and (not old or old.deleted) then
      result.unchanged=result.unchanged+1
      return "same"
    end
    if not old and not allow_copy and seen_leaf[path:match("%d+$")] then review(path,"可能已重新编组；确认这是新实例后可允许新增"); return end
    return "change",old and not old.deleted and old or nil
  end
  for _,key in ipairs(p.removed) do
    local action,old=inspect(key,"deleted",true)
    if action then
      removed[key]={old=old,action=action}
      if old then result.delete=result.delete+#old.ids end
    end
  end
  for _,row in ipairs(p.items) do
    local action,old=inspect(row.path,row.digest,false)
    if action then
      table.insert(queue,{row=row,old=old,action=action})
      if action=="change" and old and openings.supports(old.kind) then
        for _,h in ipairs(ctx.hosts) do
          for i=#h.occupied,1,-1 do if h.occupied[i].id==old.ids[1] then table.remove(h.occupied,i) end end
        end
      end
    end
  end
  local deleting={}
  for _,entry in pairs(removed) do if entry.old then for _,id in ipairs(entry.old.ids) do deleting[id]=true end end end
  for i=#ctx.hosts,1,-1 do
    local h=ctx.hosts[i]
    if deleting[h.id] then
      for _,o in ipairs(h.occupied) do if not deleting[o.id] then review(tostring(h.id),"删除墙会连带删除未选择的洞口") end end
      table.remove(ctx.hosts,i)
    else
      for j=#h.occupied,1,-1 do if deleting[h.occupied[j].id] then table.remove(h.occupied,j) end end
    end
  end
  table.sort(queue,function(a,b)
    local x,y=openings.supports(a.row.kind),openings.supports(b.row.kind)
    if x~=y then return not x end
    return a.row.path<b.row.path
  end)
  for _,entry in ipairs(queue) do
    if entry.action=="change" then
      local parts,reason=make_plan(entry.row,entry.old,ctx)
      if not parts then review(entry.row.path,reason)
      else
        entry.parts=parts
        local action=entry.old and "update" or "create"
        result[action]=result[action]+#parts
        for _,part in ipairs(parts) do
          if part.opening and part.opening.upper then result.create=result.create-1 end
        end
      end
    end
  end
  if not apply or #result.review>0 then return result end
  local changed=false
  -- Record source mappings after the engine has consolidated the new wall bands.
  -- Both source paths then reference the surviving host, including after save/undo.
  local merged,host_marks={},{}
  local ids=ccad.array()
  for id in pairs(deleting) do table.insert(ids,id) end
  if #ids>0 then
    local deleted=ccad.run("elements_delete",{ids=ids}).deleted
    for _,id in ipairs(deleted) do check(deleting[id],"删除会影响未选择的构件"); deleting[id]=nil end
    check(not next(deleting),"部分构件无法删除")
  end
  for key in pairs(removed) do
    if not state.paths[key] or state.paths[key].rev~=p.revision then
      state.paths[key]={rev=p.revision,digest="deleted",deleted=true}; changed=true
    end
  end
  for _,entry in ipairs(queue) do
    local row=entry.row
    if entry.parts then
      local record={kind=row.kind,rev=p.revision,digest=row.digest,ids=ccad.array(),base=ccad.array()}
      for _,part in ipairs(entry.parts) do
        local id=write_part(part,ctx.catalog)
        table.insert(record.ids,id)
        local opening=part.opening
        if opening and opening.gap then
          local host=opening.host
          if opening.upper then merged[opening.upper.id]=host.id end
          host_marks[host.id]={source_path=host.source,upper_source=opening.upper and opening.upper.source,
            lintel_source=opening.lower_lintel and true or nil}
        end
      end
      state.paths[row.path]=record
      changed=true
    elseif state.paths[row.path].rev~=p.revision then state.paths[row.path].rev=p.revision; changed=true end
  end
  for _,entry in ipairs(queue) do
    if entry.parts then
      local record=state.paths[entry.row.path]
      for i,id in ipairs(record.ids) do
        id=merged[id] or id
        record.ids[i]=id
        ccad.data.set(id,host_marks[id] or {source_path=entry.row.path,finish=finishes.labels[entry.row.kind] and entry.row.kind or nil})
        table.insert(record.base,snapshot(ccad.run("element_get",{id=id})))
      end
    end
  end
  if changed then data.sync=state; ccad.data.set(nil,data) end
  result.applied=true
  return result
end

local file_schema={properties={path={type="string",ui="open_path",extensions={"ccsync"},remember_path="su_selection",title="SU 同步文件"},
  allow_copy={type="boolean",default=false,title="确认重复实例路径末段为新增副本"}},required={"path"}}
for _,mode in ipairs({"preview","apply"}) do
  local apply=mode=="apply"
  ccad.command{name="sync_"..mode,title=apply and "应用 SU 更新" or "预览 SU 更新",kind=apply and "edit" or "query",
    params=file_schema,run=function(args) return exchange(ccad.json.decode(ccad.file.read(args.path)),apply,args.allow_copy) end}
end
ccad.command{name="sync_reference",title="导出 SU 参考模型",kind="query",
  params={properties={path={type="string",ui="save_path",extensions={"skp"},title="参考模型文件"}},required={"path"}},
  run=function(args) return ccad.run("skp_export",{path=args.path}) end}
local function receive_auto(args)
  local packet=ccad.json.decode(ccad.file.read(args.path))
  check(type(packet)=="table" and type(packet.removed)=="table" and #packet.removed==0,"删除请求请手动预览并应用")
  if args.source then check(args.source==packet.model,"来源模型已改变，自动接收已暂停") end
  local report=exchange(packet,true,false)
  report.source=packet.model
  report.status=report.applied and string.format("SU 自动接收中 · 新增 %d，更新 %d",report.create,report.update)
    or "自动接收已暂停，请预览并核对构件"
  return report
end
ccad.command{name="sync_auto_start",title="开启自动接收",kind="edit",params=file_schema,run=receive_auto}
ccad.command{name="sync_auto_receive",title="接收自动更新",kind="edit",
  params={properties={path=file_schema.properties.path,source={type="string"}},required={"path","source"}},run=receive_auto}
ccad.command{name="sync_auto_stop",title="关闭自动接收",kind="query",run=function() return {status="SU 自动接收已关闭"} end}
ccad.command{name="finish_quantities",title="装修工程量",kind="query",run=finishes.report}
return exchange
