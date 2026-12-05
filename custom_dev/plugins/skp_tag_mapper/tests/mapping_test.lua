local function tagged_component(level)
  local component_type = ccad.run("types_list", { category = "component" })[1].id
  local object = ccad.run("component_place", { type = component_type, position = { 4, 6 }, level = level })
  local tag = { name = "Tag", value = { Single = { measure = "IFCLABEL", value = { Text = "Test Wall" } } } }
  ccad.run("element_set", {
    id = object.id,
    params = { properties = { { name = "SketchUp", properties = { tag } } } },
  })
  return object.id
end

function test_scan_and_convert_on_source_level()
  local t = ccad.test
  local level = ccad.run("level_create", { name = "Mapper level", elevation = 12 }).id
  tagged_component(level)
  local scan = ccad.run("skp_tag_mapper__scan_skp_tags", {})
  t.eq(#scan.groups, 1)
  t.eq(scan.groups[1].tag, "Test Wall")
  t.eq(scan.groups[1].count, 1)
  t.eq(scan.groups[1].guessed_category, "wall")
  local wall_type = scan.available_types.wall[1].id
  local result = ccad.run("skp_tag_mapper__apply_tag_mapping", {
    mappings = { { tag = "Test Wall", target_category = "wall", target_type_id = wall_type } },
    delete_original = true,
  })
  t.eq(result, { converted = 1, deleted = 1 })
  t.eq(#ccad.run("elements_list", { category = "component" }), 0)
  local walls = ccad.run("elements_list", { category = "wall" })
  t.eq(#walls, 1)
  local wall = ccad.run("element_get", { id = walls[1].id })
  t.eq(wall.level.id, level)
  t.eq(wall.type.id, wall_type)
end

function test_missing_replacement_keeps_original()
  local id = tagged_component()
  for _, rule in ipairs({
    { tag = "Test Wall", target_category = "component" },
    { tag = "Test Wall", target_category = "component", target_type_id = ccad.null },
  }) do
    local result = ccad.run("skp_tag_mapper__apply_tag_mapping", { mappings = { rule }, delete_original = true })
    ccad.test.eq(result, { converted = 0, deleted = 0 })
    ccad.test.eq(ccad.run("element_get", { id = id }).category, "component")
  end
end
