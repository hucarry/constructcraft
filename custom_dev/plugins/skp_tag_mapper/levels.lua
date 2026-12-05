local M = {}
local EPS = 0.000001
local categories = {wall=true,column=true,beam=true,floor=true}

function M.project()
  local levels=ccad.run("levels_list",{})
  local by_id={}
  for _,level in ipairs(levels) do by_id[level.id]=level end
  return {levels=levels,by_id=by_id}
end

local function nearest(project,z)
  local best
  for _,level in ipairs(project.levels) do
    if not best or math.abs(level.elevation-z)<math.abs(best.elevation-z)-EPS then best=level end
  end
  return best
end

local function next_above(project,base)
  for _,level in ipairs(project.levels) do
    if level.elevation>base.elevation+EPS then return level end
  end
end

local function different(a,b)
  return a==nil or math.abs(a-b)>EPS
end

local function describe(level,offset)
  return string.format("%s（%+.0f mm）",level.name,offset*1000)
end

-- All z values are in project coordinates until the target level is chosen.
local function plan(project,category,base_z,top_z,options,source_level)
  local vertical=category=="wall" or category=="column"
  local base=options.level and project.by_id[options.level] or
    (vertical and project.by_id[source_level] or nearest(project,top_z))
  if options.level and not project.by_id[options.level] then return nil,"所选基准标高已不存在" end
  if not base then return nil,"项目没有可用标高" end
  local snap=options.mode=="snap"
  local offset=snap and 0 or (vertical and base_z or top_z)-base.elevation
  local result={level=base.id,offset=offset,description=describe(base,offset)}
  if not vertical then return result end
  local upper
  if options.top_level then
    upper=project.by_id[options.top_level]
    if not upper or upper.elevation<=base.elevation then return nil,"顶部标高必须高于基准标高" end
  else
    upper=next_above(project,base)
  end
  result.height=top_z-base_z
  result.top="Unconnected"
  if upper then
    local top_offset=snap and 0 or top_z-upper.elevation
    local height=upper.elevation+top_offset-base.elevation-offset
    if height<0.01-EPS then return nil,"顶部与底部间距小于 10 mm" end
    result.height=height
    result.top={Level={level=upper.id,offset=top_offset}}
    result.description=result.description.." → "..describe(upper,top_offset)
  else
    result.description=result.description.." → 固定高度"
  end
  return result
end

function M.source(project,e,box,cat)
  if not categories[cat] or not box then return nil end
  local z=project.by_id[e.level.id].elevation+(e.params.base_offset or 0)+box.min_z
  return plan(project,cat,z,z+box.dz,{},e.level.id)
end

local function native_plan(project,e,options)
  local p,cat=e.params,e.category
  local z=project.by_id[e.level.id].elevation
  local base_z,top_z,old_top
  if cat=="wall" or cat=="column" then
    base_z=z+p.base_offset
    old_top=type(p.top)=="table" and p.top.Level or nil
    top_z=old_top and project.by_id[old_top.level].elevation+old_top.offset or base_z+p.height
    if p.attach_top then return nil,"墙顶已附着到屋顶或楼板" end
  else
    top_z=z+(cat=="beam" and p.top_offset or p.height_offset)
  end
  local goal,reason=plan(project,cat,base_z,top_z,options,e.level.id)
  if not goal then return nil,reason end
  local patch={}
  if base_z then
    if different(p.base_offset,goal.offset) then patch.base_offset=goal.offset end
    local target=type(goal.top)=="table" and goal.top.Level
    if target and (not old_top or old_top.level~=target.level or different(old_top.offset,target.offset))
        or not target and old_top then patch.top=goal.top end
    if not target and different(p.height,goal.height) then patch.height=goal.height end
    if options.mode=="snap" and p.profile and different(top_z-base_z,goal.height) then
      return nil,"墙立面轮廓需手动调整高度"
    end
  else
    local field=cat=="beam" and "top_offset" or "height_offset"
    if different(p[field],goal.offset) then patch[field]=goal.offset end
    if cat=="beam" and type(p.end_offset)=="number" then
      local finish=goal.offset+(p.end_offset-p.top_offset)
      if different(p.end_offset,finish) then patch.end_offset=finish end
    end
  end
  goal.patch=patch
  goal.changed=next(patch)~=nil or e.level.id~=goal.level
  if goal.changed and (e.pinned or type(e.group)=="number") then return nil,"构件已固定或属于组" end
  return goal
end

function M.apply(project,e,options)
  local goal,reason=native_plan(project,e,options)
  if goal and goal.changed then
    ccad.run("element_set",{id=e.id,level=goal.level~=e.level.id and goal.level or nil,params=goal.patch})
  end
  return goal,reason
end

local function batch(args,apply)
  local project=M.project()
  local wanted={}
  for _,id in ipairs(args.ids or {}) do wanted[id]=true end
  local rows=ccad.array()
  local changed,review=0,0
  for _,cat in ipairs({"wall","column","beam","floor"}) do
    for _,item in ipairs(ccad.run("elements_list",{category=cat})) do
      if not args.ids or wanted[item.id] then
        local e=ccad.run("element_get",{id=item.id})
        local group=cat=="beam" and "structural_beam" or (e.params.structural and "structural_" or "architectural_")..cat
        if not args.group or args.group=="all" or args.group==group then
          local goal,reason=native_plan(project,e,args)
          if not goal then review=review+1
          elseif goal.changed then
            changed=changed+1
            if apply then ccad.run("element_set",{id=e.id,level=goal.level~=e.level.id and goal.level or nil,params=goal.patch}) end
          end
          table.insert(rows,{id=e.id,group=group,from=e.level.name,description=goal and goal.description,
            changed=goal and goal.changed or false,reason=reason})
        end
      end
    end
  end
  return {rows=rows,changed=changed,review=review}
end

local schema={properties={group={type="string"},level={type="integer"},top_level={type="integer"},
  mode={type="string",enum={"preserve","snap"}},ids={type="array",items={type="integer"}}}}
ccad.command{name="open_levels",title="项目标高对齐",kind="query",run=function() return ccad.run("levels_list",{}) end}
ccad.command{name="preview_levels",title="预览标高对齐",kind="query",params=schema,run=function(args) return batch(args,false) end}
ccad.command{name="apply_levels",title="应用标高对齐",kind="edit",params=schema,run=function(args) return batch(args,true) end}
return M
