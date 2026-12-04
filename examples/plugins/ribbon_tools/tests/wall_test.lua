function test_ribbon_wall_commands_create_native_geometry()
  local t = ccad.test
  local straight = ccad.run("ribbon_tools__wall", {start = {0, 0}, length = 4, height = 3})
  local wall = ccad.run("element_get", {id = straight.id})
  t.near(wall.derived.length, 4, 1e-6)
  t.near(wall.params.height, 3, 1e-6)
  local curved = ccad.run("ribbon_tools__arc", {start = {0, 5}, length = 6})
  local arc = ccad.run("element_get", {id = curved.id})
  t.near(arc.derived.length, math.pi * 3, 1e-4)
end
