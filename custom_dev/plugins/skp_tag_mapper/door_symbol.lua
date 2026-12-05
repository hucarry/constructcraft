-- Imported door symbols for plans. An explicit type name takes precedence
-- over the width convention for an otherwise unspecified door.
local M = {}
local wide_door = 1.8

local function sliding_leaves(name,width)
  local lower=name:lower()
  if not (lower:find("推拉",1,true) or lower:find("移门",1,true) or lower:find("sliding",1,true)) then
    if lower:find("平开",1,true) or lower:find("单扇",1,true) or lower:find("双开",1,true)
        or lower:find("子母",1,true) or lower:find("折叠",1,true) or lower:find("hinged",1,true)
        or lower:find("swing",1,true) or width<=wide_door then return nil end
  end
  local count=tonumber(lower:match("(%d+)%s*扇")) or ({["三"]=3,["四"]=4})[lower:match("(三)扇") or lower:match("(四)扇")]
  return count and count>=2 and count<=12 and count or 2
end

function M.apply(name,def,width)
  if def.opening.own_symbol then return false end
  local leaves=sliding_leaves(name,width)
  if not leaves then return false end
  for _,item in ipairs(def.items) do item.in_plan=false end
  def.opening.own_symbol=true
  local panel=width/leaves
  local lap=math.min(0.025,panel/8)
  for i=1,leaves do
    local left=-width/2+(i-1)*panel-(i>1 and lap or 0)
    local right=-width/2+i*panel+(i<leaves and lap or 0)
    table.insert(def.items,{name="Sliding panel "..i,material="",in_plan=true,plan_only=true,
      shape={Box={x=tostring(left),y=i%2==1 and "-0.028" or "0.004",z="0",
        width=tostring(right-left),depth="0.024",height="0.01"}}})
  end
  return true
end

return M
