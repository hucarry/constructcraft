local function box_type(name, x, y, z, slope)
  local vertices = {{0,0,0},{x,0,0},{x,y,0},{0,y,0},{0,0,z},{x,0,z},{x,y,z},{0,y,z}}
  if slope then
    for _, vertex in ipairs(vertices) do vertex[3] = vertex[3] + vertex[1] / 4 end
  end
  local faces = {{3,2,1,0},{4,5,6,7},{0,1,5,4},{1,2,6,5},{2,3,7,6},{3,0,4,7}}
  return ccad.run("component_create", {name=name, def={items={{name="Mesh",
    shape={Mesh={vertices=vertices,faces=faces}}}}}}).id
end

local function tagged_component(level, component_type, name)
  component_type = component_type or box_type("SU wall",4,0.24,2.36)
  local object = ccad.run("component_place", { type = component_type, position = { 4, 6 }, level = level })
  local tag = { name = "Tag", value = { Single = { measure = "IFCLABEL", value = { Text = name or "Test Wall" } } } }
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
    mappings = { { tag = "Test Wall", target_category = "wall", size_mode = "type", target_type_id = wall_type } },
    delete_original = true,
  })
  t.eq(result, { converted = 1, deleted = 1, review = 0 })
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
    ccad.test.eq(result, { converted = 0, deleted = 0, review = 1 })
    ccad.test.eq(ccad.run("element_get", { id = id }).category, "component")
  end
end

function test_mixed_beam_sections_and_repeat_matching()
  local t = ccad.test
  for i, dims in ipairs({{2.68,0.24,0.64},{4,0.24,0.64},{3,0.18,0.45}}) do
    tagged_component(nil,box_type("Box " .. i, table.unpack(dims)),"S-Beam")
  end
  local sloped = tagged_component(nil,box_type("Slope",3,0.24,0.64,true),"S-Beam")
  local beam = ccad.run("types_list",{category="beam"})[1]
  local args = {mappings={{tag="S-Beam",target_category="beam",target_type_id=beam.id}},delete_original=false}
  local before = #ccad.run("types_list",{category="beam"})
  local preview = ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,1)
  t.eq(#preview.groups["S-Beam"],3)
  t.eq(#preview.groups["S-Beam"][1].ids,2)
  t.eq(preview.groups["S-Beam"][1].source,"240 × 640 mm")
  t.eq(#ccad.run("types_list",{category="beam"}),before)
  local result = ccad.run("skp_tag_mapper__apply_tag_mapping",args)
  t.eq(result,{converted=3,deleted=0,review=1})
  local created = ccad.run("elements_list",{category="beam"})
  local lengths = {2.68,4,3}
  for i, item in ipairs(created) do
    local elem = ccad.run("element_get",{id=item.id})
    local section = ccad.run("type_get",{type=elem.type.id}).params
    t.near(section.width, i == 3 and 0.18 or 0.24, 1e-8)
    t.near(section.height, i == 3 and 0.45 or 0.64, 1e-8)
    t.near(elem.params["end"][1]-elem.params.start[1],lengths[i],1e-8)
  end
  t.eq(#ccad.run("types_list",{category="beam"}),before+2)
  args.delete_original = true
  ccad.run("skp_tag_mapper__apply_tag_mapping",args)
  t.eq(#ccad.run("types_list",{category="beam"}),before+2)
  t.eq(ccad.run("elements_list",{category="component"})[1].id,sloped)
end

function test_adjust_one_layer_and_keep_base_construction()
  local t = ccad.test
  tagged_component(nil,box_type("Slab mesh",2.18,0.92,0.10),"S-Floor")
  local base = ccad.run("types_list",{category="floor"})[1].id
  local original = ccad.run("type_get",{type=base}).params.layers
  local rule = {tag="S-Floor",target_category="floor",target_type_id=base}
  local args = {mappings={rule}}
  t.eq(ccad.run("skp_tag_mapper__preview_tag_mapping",args).review,1)
  rule.layer_index = 2
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args).converted,1)
  local floor = ccad.run("elements_list",{category="floor"})[1]
  local elem = ccad.run("element_get",{id=floor.id})
  local layers = ccad.run("type_get",{type=elem.type.id}).params.layers
  t.eq(layers[1],original[1])
  t.near(layers[1].thickness + layers[2].thickness,0.10,1e-8)
  t.eq(ccad.run("type_get",{type=base}).params.layers,original)
end
function test_wall_layer_choice_and_rotated_column_on_upper_level()
  local t = ccad.test
  local floor = ccad.run("level_create", {name="Upper",elevation=10}).id
  local wall = tagged_component(floor,box_type("Wall mesh",0.24,4.25,2.36),"A-Wall")
  local wall_base = ccad.run("types_list",{category="wall"})[1].id
  local col = tagged_component(floor,box_type("Column mesh",0.25,0.35,2.4),"S-Column")
  ccad.run("element_set",{id=col,params={rotation_deg=30,base_offset=0.4}})
  local args = {mappings={
    {tag="A-Wall",target_category="wall",target_type_id=wall_base,layer_index=2},
    {tag="S-Column",target_category="column"},
  }}
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=2,deleted=2,review=0})
  local w = ccad.run("element_get",{id=ccad.run("elements_list",{category="wall"})[1].id})
  t.near(w.derived.thickness,0.24,1e-8)
  t.near(w.params.height,2.36,1e-8)
  t.near(w.derived.length,4.25,1e-8)
  local c = ccad.run("element_get",{id=ccad.run("elements_list",{category="column"})[1].id})
  t.eq(c.level.id,floor)
  t.near(c.params.rotation_deg,30,1e-8)
  t.near(c.params.base_offset,0.4,1e-8)
  t.near(c.params.height,2.4,1e-8)
  local section = ccad.run("type_get",{type=c.type.id}).params.section.Rectangular
  t.near(section.width,0.25,1e-8)
  t.near(section.depth,0.35,1e-8)
end
