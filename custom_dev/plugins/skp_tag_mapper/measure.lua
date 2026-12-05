-- A mesh can be resized as a straight rectangular member only when its faces
-- cover the six sides of its local bounding box. SKP rotations in plan live
-- on the placement, while scale, mirror and tilt are baked into the mesh.
local column_outline = require("column_outline")

return function(def)
  local lo = {math.huge, math.huge, math.huge}
  local hi = {-math.huge, -math.huge, -math.huge}
  local meshes = {}
  local mesh_only = true
  local rectangular = true
  for _, item in ipairs(def.items or {}) do
    if not item.plan_only then
      local mesh = item.shape.Mesh
      if not mesh or item.void then
        mesh_only = false
        rectangular = false
      else
        meshes[#meshes + 1] = mesh
        for _, v in ipairs(mesh.vertices) do
          for axis = 1, 3 do
            lo[axis] = math.min(lo[axis], v[axis])
            hi[axis] = math.max(hi[axis], v[axis])
          end
        end
      end
    end
  end
  if lo[1] == math.huge then return nil end
  local size = {}
  for axis = 1, 3 do
    size[axis] = hi[axis] - lo[axis]
    if size[axis] < 0.001 then rectangular = false end
  end
  local areas = {0, 0, 0, 0, 0, 0}
  for _, mesh in ipairs(meshes) do
    if not rectangular then break end
    for _, face in ipairs(mesh.faces) do
      local side
      for axis = 1, 3 do
        local a, b = axis % 3 + 1, (axis + 1) % 3 + 1
        local low, high, twice_area = true, true, 0
        for i, index in ipairs(face) do
          local p = mesh.vertices[index + 1]
          local q = mesh.vertices[face[i % #face + 1] + 1]
          if not p or not q then return nil end
          low = low and math.abs(p[axis] - lo[axis]) <= 0.00001
          high = high and math.abs(p[axis] - hi[axis]) <= 0.00001
          twice_area = twice_area + (p[a]-lo[a])*(q[b]-lo[b]) - (q[a]-lo[a])*(p[b]-lo[b])
        end
        if low or high then
          side = 2 * axis - (low and 1 or 0)
          areas[side] = areas[side] + math.abs(twice_area) / 2
          break
        end
      end
      if not side then rectangular = false; break end
    end
  end
  for axis = 1, 3 do
    local expected = size[axis % 3 + 1] * size[(axis + 1) % 3 + 1]
    for side = 2 * axis - 1, 2 * axis do
      if math.abs(areas[side] - expected) > expected * 0.0001 then rectangular = false end
    end
  end
  return {min_x=lo[1], min_y=lo[2], min_z=lo[3], max_x=hi[1], max_y=hi[2], max_z=hi[3],
    dx=size[1], dy=size[2], dz=size[3], rectangular=rectangular,
    outline=mesh_only and not rectangular and column_outline.extract(meshes,lo,hi) or nil}
end
