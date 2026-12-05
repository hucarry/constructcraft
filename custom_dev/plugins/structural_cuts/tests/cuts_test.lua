function test_column_cuts_wall_beam_and_floor()
  local t = ccad.test
  local column = ccad.run("column_create", {position={3,0}, height=3}).id
  local wall = ccad.run("wall_create", {start={0,0}, ["end"]={6,0}, height=3}).id
  local beam = ccad.run("beam_create", {start={3,-2}, ["end"]={3,2}, top_offset=2.9}).id
  local floor = ccad.run("floor_create", {boundary={{1,-2},{5,-2},{5,2},{1,2}}, offset=2.8}).id
  local function volume(id)
    return ccad.run("element_get", {id=id}).derived.volume
  end
  local before = {}
  for _, id in ipairs({column, wall, beam, floor}) do before[id] = volume(id) end
  local args = {cutters={column}, targets={wall,beam,floor}, rules={
    {"structural_column","architectural_wall"}, {"structural_column","beam"}, {"structural_column","floor"}
  }}
  t.eq(ccad.run("structural_cuts__preview", args).count, 3)
  t.eq(ccad.run("structural_cuts__apply", args).count, 3)
  t.near(volume(column), before[column], 1e-6)
  for _, id in ipairs({wall, beam, floor}) do t.ok(volume(id) < before[id] - 1e-6) end
  t.eq(ccad.run("structural_cuts__preview", args).count, 0)
  ccad.run("undo", {})
  for id, expected in pairs(before) do t.near(volume(id), expected, 1e-6) end
end
