-- Partition an orthogonal footprint into disjoint, square-ended wall runs.
-- Coordinates come only from the measured perimeter; each claimed grid
-- cell belongs to exactly one output rectangle.
return function(points,box)
  local function coordinates(axis)
    local values,seen={},{}
    for _,p in ipairs(points) do
      if not seen[p[axis]] then
        seen[p[axis]]=true
        table.insert(values,p[axis])
      end
    end
    table.sort(values)
    return values
  end
  local xs,ys=coordinates(1),coordinates(2)
  local nx,ny=#xs-1,#ys-1
  if nx*ny>4096 then return nil end
  local free={}
  for j=1,ny do
    local y=(ys[j]+ys[j+1])/2
    local crossings={}
    for i,p in ipairs(points) do
      local q=points[i%#points+1]
      if (p[2]>y)~=(q[2]>y) then table.insert(crossings,p[1]) end
    end
    table.sort(crossings)
    free[j]={}
    for k=1,#crossings,2 do
      for i=1,nx do
        if xs[i]>=crossings[k] and xs[i+1]<=crossings[k+1] then free[j][i]=true end
      end
    end
  end
  local cx,cy=(box.min_x+box.max_x)/2,(box.min_y+box.max_y)/2
  local parts={}
  -- Prefer long continuous strips. After a through strip is claimed, a
  -- branch terminates at its face. For a short return, a shared end face
  -- gives its direction even when the return is shorter than its thickness.
  local original={}
  for j=1,ny do
    original[j]={}
    for i=1,nx do original[j][i]=free[j][i] end
  end
  local function inside(i,j) return original[j] and original[j][i] end
  local claimed={}
  for j=1,ny do claimed[j]={} end
  while true do
    local best
    for j=1,ny do
      local available={}
      for k=j,ny do
        local start, any=nil,false
        for i=1,nx+1 do
          available[i]=free[k][i] and (k==j or available[i])
          if available[i] then
            any=true
            start=start or i
          elseif start then
            local dx,dy=xs[i]-xs[start],ys[k+1]-ys[j]
            local function consider(left,right,bottom,top,score)
              if not best or score>best.score then
                best={left=left,right=right,bottom=bottom,top=top,score=score}
              end
            end
            consider(start,i-1,j,k,dx*dy)
            -- Favor runs where both long faces coincide with the perimeter.
            local horizontal=dx>=dy
            local low,high=j,k
            if horizontal then low,high=start,i-1 end
            local first
            for at=low,high+1 do
              local backed
              if horizontal then backed=not inside(at,j-1) and not inside(at,k+1)
              else backed=not inside(start-1,at) and not inside(i,at) end
              if at<=high and backed then
                first=first or at
              elseif first then
                if horizontal then
                  local length=xs[at]-xs[first]
                  if length>=dy then consider(first,at-1,j,k,length*dy*2) end
                else
                  local length=ys[at]-ys[first]
                  if length>=dx then consider(start,i-1,first,at-1,length*dx*2) end
                end
                first=nil
              end
            end
            start=nil
          end
        end
        if not any then break end
      end
    end
    if not best then break end
    local l,r,b,t=best.left,best.right,best.bottom,best.top
    local dx,dy=(xs[r+1]-xs[l])/100000,(ys[t+1]-ys[b])/100000
    local axis=dx>=dy and 1 or 2
    local function occupied(i,j) return claimed[j] and claimed[j][i] end
    local touches_x,touches_y=false,false
    for _,i in ipairs({l-1,r+1}) do
      local full=true
      for j=b,t do if not occupied(i,j) then full=false; break end end
      touches_x=touches_x or full
    end
    for _,j in ipairs({b-1,t+1}) do
      local full=true
      for i=l,r do if not occupied(i,j) then full=false; break end end
      touches_y=touches_y or full
    end
    if math.max(dx,dy)<2*math.min(dx,dy) and touches_x~=touches_y then axis=touches_x and 1 or 2 end
    if math.min(dx,dy)<0.001 then return nil end
    for j=b,t do
      for i=l,r do free[j][i]=nil; claimed[j][i]=true end
    end
    table.insert(parts,{min_x=cx+xs[l]/100000,max_x=cx+xs[r+1]/100000,
      min_y=cy+ys[b]/100000,max_y=cy+ys[t+1]/100000,
      min_z=box.min_z,max_z=box.max_z,dx=dx,dy=dy,dz=box.dz,rectangular=true,
      wall_axis=axis,wall_thickness=axis==1 and dy or dx,square_ends=true})
  end
  return #parts>=2 and parts or nil
end
