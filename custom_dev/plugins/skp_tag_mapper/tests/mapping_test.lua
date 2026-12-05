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
local function tagged_prism(name, outline, shift)
  local vertices, faces, bottom, top = {}, {}, {}, {}
  local n = #outline
  for _, p in ipairs(outline) do table.insert(vertices, {p[1], p[2], 0.2}) end
  for i, p in ipairs(outline) do
    table.insert(vertices, {p[1] + (shift or 0), p[2], 3.4})
    table.insert(bottom, 1, i-1)
    table.insert(top, n+i-1)
    local j = i % n
    table.insert(faces, {i-1,j,n+j,n+i-1})
  end
  table.insert(faces, bottom)
  table.insert(faces, top)
  local ty = ccad.run("component_create",{name=name,def={items={{name=name,shape={Mesh={vertices=vertices,faces=faces}}}}}}).id
  return tagged_component(nil,ty,"S-Column")
end

function test_su_irregular_columns_preserve_shape_placement_and_types()
  local t = ccad.test
  local l = {{0,0},{0.6,0},{0.6,0.2},{0.2,0.2},{0.2,0.8},{0,0.8}}
  local tee = {{0,0},{0.8,0},{0.8,0.2},{0.5,0.2},{0.5,0.6},{0.3,0.6},{0.3,0.2},{0,0.2}}
  local polygon = {{0,0},{0.6,0},{0.6,0.4},{0.2,0.8},{0,0.8}}
  local l_id = tagged_prism("L",l)
  ccad.run("element_set",{id=l_id,params={rotation_deg=90,base_offset=0.4}})
  tagged_prism("T",tee)
  tagged_prism("Polygon",polygon)
  local lean = tagged_prism("Tilted",l,0.1)
  local args = {mappings={{tag="S-Column",target_category="column"}},delete_original=false}
  local before = #ccad.run("types_list",{category="column"})
  local preview = ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,1)
  t.eq(#ccad.run("types_list",{category="column"}),before)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=3,deleted=0,review=1})
  for i, item in ipairs(ccad.run("elements_list",{category="column"})) do
    local col = ccad.run("element_get",{id=item.id})
    local ty = ccad.run("type_get",{type=col.type.id})
    local sec = ccad.run("profile_get",{profile=ty.params.profile})
    t.eq(sec.shape,({"concrete_l","concrete_t","sketch"})[i])
    t.near(col.params.height,3.2,1e-8)
    if i==1 then
      t.near(sec.properties.area,0.24,1e-8)
      t.near(col.params.rotation_deg,90,1e-8)
      t.near(col.params.base_offset,0.6,1e-8)
      t.near(col.params.position[1],3.6,1e-8)
      t.near(col.params.position[2],6.3,1e-8)
    end
    local source=({l,tee,polygon})[i]
    local angle=math.rad(ty.params.profile_rotation_deg or 0)
    local cx,cy=({0.3,0.4,0.3})[i],({0.4,0.3,0.4})[i]
    for _,p in ipairs(source) do
      local found=false
      for _,v in ipairs(sec.outline.outer) do
        local x=v[1]*math.cos(angle)-v[2]*math.sin(angle)+cx
        local y=v[1]*math.sin(angle)+v[2]*math.cos(angle)+cy
        if math.abs(p[1]-x)<1e-7 and math.abs(p[2]-y)<1e-7 then found=true end
      end
      t.ok(found)
    end
  end
  args.delete_original=true
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=3,deleted=3,review=1})
  t.eq(#ccad.run("types_list",{category="column"}),before+3)
  t.eq(ccad.run("elements_list",{category="component"})[1].id,lean)
end
local function mapped_window(tag, x, y, angle, sill, ty)
  local id = tagged_component(nil,ty,tag)
  ccad.run("element_set",{id=id,params={position={x,y},rotation_deg=angle,base_offset=sill}})
  return id
end

function test_windows_match_wall_station_size_sill_and_reuse_types()
  local t=ccad.test
  local wall=ccad.run("wall_create",{start={8,0},["end"]={8,10},base_offset=0.2,height=3.4}).id
  local ty=box_type("SU frame",1.8,0.12,1.4)
  local first=mapped_window("A-窗",8.06,1,90,1.1,ty)
  mapped_window("A-窗",8.06,5,90,1.1,ty)
  local scan=ccad.run("skp_tag_mapper__scan_skp_tags",{})
  t.eq(scan.groups[1].guessed_category,"window")
  local original=scan.available_types.window[1].id
  local args={mappings={{tag="A-窗",target_category="window",target_type_id=original}},delete_original=false}
  local before=#ccad.run("types_list",{category="window"})
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,0)
  t.ok(preview.groups["A-窗"][1].location:find("#"..wall,1,true))
  t.eq(#ccad.run("types_list",{category="window"}),before)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=2,deleted=0,review=0})
  local placed=ccad.run("elements_list",{category="window"})
  t.eq(#placed,2)
  local window=ccad.run("element_get",{id=placed[1].id})
  t.eq(window.params.host,wall)
  t.near(window.params.offset,1.9,1e-8)
  t.near(window.params.sill_height,0.9,1e-8)
  local function dimensions(id)
    local def=ccad.run("type_get",{type=id}).params.def
    local values={}
    for _,p in ipairs(def.params) do values[p.name]=p.value end
    return {values[def.opening.width] or tonumber(def.opening.width),values[def.opening.height] or tonumber(def.opening.height)}
  end
  local native=ccad.run("type_get",{type=window.type.id})
  t.eq(native.category,"window")
  local mesh=native.params.def.items[1].shape.Mesh
  local src=ccad.run("type_get",{type=ty}).params.def.items[1].shape.Mesh
  t.eq(mesh.faces,src.faces)
  for i,v in ipairs(src.vertices) do
    t.near(mesh.vertices[i][1],v[1]-0.9,1e-8)
    t.near(mesh.vertices[i][2],v[2]-0.06,1e-8)
    t.near(mesh.vertices[i][3],v[3],1e-8)
  end
  t.eq(dimensions(window.type.id),{1.8,1.4})
  t.eq(dimensions(original),{1.2,1.2})
  t.eq(#ccad.run("types_list",{category="window"}),before+1)
  t.eq(ccad.run("skp_tag_mapper__preview_tag_mapping",args).review,2)
  t.eq(ccad.run("element_get",{id=first}).category,"component")
end

function test_window_and_su_wall_convert_together()
  local t=ccad.test
  mapped_window("Window",1,0.05,0,0.95,box_type("SU window",1.2,0.10,1.2))
  mapped_window("Wall",0,0,0,0,box_type("SU wall",5,0.20,3))
  local args={mappings={{tag="Window",target_category="window"},{tag="Wall",target_category="wall",layer_index=2}}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,0)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=2,deleted=2,review=0})
  local w=ccad.run("elements_list",{category="window"})[1]
  local win=ccad.run("element_get",{id=w.id})
  t.eq(win.params.host,ccad.run("elements_list",{category="wall"})[1].id)
  t.near(win.params.sill_height,0.95,1e-8)
end

function test_ambiguous_and_missing_window_hosts_keep_sources()
  local t=ccad.test
  local ty=box_type("SU window",1.5,0.10,1.2)
  mapped_window("Window",1,0,0,0.95,ty)
  mapped_window("Window",1,5,0,0.95,ty)
  for _,y in ipairs({0,0.08}) do ccad.run("wall_create",{start={0,y},["end"]={5,y}}) end
  local args={mappings={{tag="Window",target_category="window"}}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,2)
  t.eq(#preview.groups.Window,2)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=0,deleted=0,review=2})
  t.eq(#ccad.run("elements_list",{category="component"}),2)
  t.eq(#ccad.run("elements_list",{category="window"}),0)
end
function test_branched_su_wall_splits_into_straight_walls()
  local t=ccad.test
  -- Three returns, a through wall and a short spur at its right end.
  local shape={{0,2},{8,2},{8,18},{12,18},{12,16},{10,16},{10,2},
    {24,2},{24,-1},{22,-1},{22,0},{2,0},{2,-24},{7,-24},{7,-30},
    {9,-30},{9,-32},{5,-32},{5,-26},{0,-26}}
  for _,p in ipairs(shape) do p[1],p[2]=p[1]*0.12,p[2]*0.12 end
  local source=tagged_prism("Branched walls",shape)
  ccad.run("element_set",{id=source,params={rotation_deg=90,base_offset=0.4}})
  local args={mappings={{tag="S-Column",target_category="wall",layer_index=2}}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,0)
  t.ok(preview.groups["S-Column"][1].source:find("8 段直墙",1,true))
  t.eq(#ccad.run("elements_list",{category="wall"}),0)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=0})
  local walls=ccad.run("elements_list",{category="wall"})
  t.eq(#walls,8)
  t.eq(#ccad.run("elements_list",{category="column"}),0)
  local total_volume=0
  local axes={
    {9,17,12,17},{9,1,9,17},{1,1,23,1},{23,-1,23,1},
    {1,-25,1,1},{1,-25,6,-25},{6,-31,6,-25},{6,-31,9,-31},
  }
  for _,row in ipairs(walls) do
    local wall=ccad.run("element_get",{id=row.id})
    total_volume=total_volume+wall.derived.volume
    t.near(wall.derived.thickness,0.24,1e-6)
    t.near(wall.params.base_offset,0.6,1e-6)
    t.near(wall.params.height,3.2,1e-6)
    local a,b=wall.params.start,wall.params["end"]
    local match
    for i,line in ipairs(axes) do
      if math.abs(a[1]-(4-line[2]*0.12))<1e-6 and math.abs(a[2]-(6+line[1]*0.12))<1e-6
          and math.abs(b[1]-(4-line[4]*0.12))<1e-6 and math.abs(b[2]-(6+line[3]*0.12))<1e-6 then match=i; break end
    end
    t.ok(match)
    table.remove(axes,match)
  end
  local twice_area=0
  for i,p in ipairs(shape) do
    local q=shape[i % #shape+1]
    twice_area=twice_area+p[1]*q[2]-p[2]*q[1]
  end
  t.near(total_volume,math.abs(twice_area)*0.5*3.2,1e-5)
end
function test_split_walls_host_windows_and_leave_uncertain_wall_footprints_in_review()
  local t=ccad.test
  local wall=tagged_prism("Long L",{{0,0},{12,0},{12,0.24},{0.24,0.24},{0.24,2},{0,2}})
  local uncertain=tagged_prism("Diagonal footprint",{{0,0},{5,0},{5,0.18},{0.3,0.18},{0.25,2},{0,2}})
  mapped_window("A-窗",6,6.06,0,1.1,box_type("Window frame",1.5,0.12,1.2))
  local args={mappings={{tag="S-Column",target_category="wall",layer_index=2},
    {tag="A-窗",target_category="window"}}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,1)
  t.ok(preview.groups["A-窗"][1].location:find("#"..wall,1,true))
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=2,deleted=2,review=1})
  t.eq(ccad.run("elements_list",{category="component"})[1].id,uncertain)
  t.eq(#ccad.run("elements_list",{category="wall"}),2)
  local win=ccad.run("element_get",{id=ccad.run("elements_list",{category="window"})[1].id})
  local host=ccad.run("element_get",{id=win.params.host})
  t.near(host.derived.length,11.88,1e-6)
  t.near(win.params.offset,2.63,1e-6)
end
function test_mixed_thickness_t_wall_preserves_both_sizes_and_source_footprint()
  local t=ccad.test
  tagged_prism("Mixed T",{{0,0},{4,0},{4,0.24},{1.62,0.24},{1.62,2},{1.5,2},{1.5,0.24},{0,0.24}})
  local args={mappings={{tag="S-Column",target_category="wall",layer_index=2}}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,0)
  t.ok(preview.groups["S-Column"][1].source:find("120 / 240 mm",1,true))
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=0})
  local volume,widths=0,{}
  for _,row in ipairs(ccad.run("elements_list",{category="wall"})) do
    local w=ccad.run("element_get",{id=row.id})
    widths[math.floor(w.derived.thickness*1000+0.5)]=true
    volume=volume+w.derived.volume
    t.eq(w.params.join_start,false)
    t.eq(w.params.join_end,false)
  end
  t.ok(widths[120] and widths[240])
  t.near(volume,(4*0.24+1.76*0.12)*3.2,1e-6)
end
function test_existing_window_gap_between_two_wall_bands()
  local t=ccad.test
  local function band(base,height)
    return ccad.run("wall_create",{start={0,0},["end"]={1.66,0},height=height,base_offset=base}).id
  end
  local lower=band(0,0.4)
  local upper=band(2.2,0.6)
  mapped_window("PR-窗",0,-0.05,0,0.4,box_type("Imported casement",1.66,0.1,1.8))
  local args={mappings={{tag="PR-窗",target_category="window"}}}
  t.eq(ccad.run("skp_tag_mapper__preview_tag_mapping",args).review,0)
  t.near(ccad.run("element_get",{id=lower}).params.height,0.4,1e-8)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=0})
  local win=ccad.run("element_get",{id=ccad.run("elements_list",{category="window"})[1].id})
  t.eq(ccad.run("type_get",{type=win.type.id}).category,"window")
  t.eq(win.params.host,lower)
  t.near(win.params.offset,0.83,1e-8)
  t.near(win.params.sill_height,0.4,1e-8)
  local host=ccad.run("element_get",{id=lower})
  t.eq(host.params.start,{0,0})
  t.eq(host.params["end"],{1.66,0})
  -- Allow the wall mesher's small jamb clearance at each end.
  t.near(host.derived.volume,1.66*host.derived.thickness*(0.4+0.6),0.0001)
  t.near(host.derived.height,2.8,1e-8)
  t.eq(#ccad.run("elements_list",{category="wall"}),1)
  ccad.run("undo",{})
  t.near(ccad.run("element_get",{id=upper}).params.base_offset,2.2,1e-8)
end
function test_imported_door_uses_lintel_and_preserves_its_mesh()
  local t=ccad.test
  local host=ccad.run("wall_create",{start={0,0},["end"]={0.9,0},base_offset=2.15,height=0.65}).id
  local source_type=box_type("SU door leaf",0.9,0.12,2.1)
  mapped_window("PR-门",0,-0.06,0,0.05,source_type)
  local scan=ccad.run("skp_tag_mapper__scan_skp_tags",{})
  t.eq(scan.groups[1].guessed_category,"door")
  local args={mappings={{tag="PR-门",target_category="door"}}}
  t.eq(ccad.run("skp_tag_mapper__preview_tag_mapping",args).review,0)
  t.near(ccad.run("element_get",{id=host}).params.base_offset,2.15,1e-8)
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=0})
  local door=ccad.run("element_get",{id=ccad.run("elements_list",{category="door"})[1].id})
  local wall=ccad.run("element_get",{id=host})
  t.eq(door.params.host,host)
  t.near(door.params.offset,0.45,1e-8)
  t.near(wall.params.base_offset,0,1e-8)
  t.near(door.params.sill_height,0.05,1e-8)
  t.near(wall.params.base_offset+wall.params.height,2.8,1e-8)
  local ty=ccad.run("type_get",{type=door.type.id})
  t.eq(ty.category,"door")
  local mesh=ty.params.def.items[1].shape.Mesh
  local src=ccad.run("type_get",{type=source_type}).params.def.items[1].shape.Mesh
  t.eq(mesh.faces,src.faces)
  for i,v in ipairs(src.vertices) do
    t.near(mesh.vertices[i][1],v[1]-0.45,1e-8)
    t.near(mesh.vertices[i][2],v[2]-0.06,1e-8)
    t.near(mesh.vertices[i][3],v[3],1e-8)
  end
end

function test_door_selected_type_and_missing_host()
  local t=ccad.test
  ccad.run("wall_create",{start={0,0},["end"]={5,0},height=3})
  local ty=box_type("Imported door",0.9,0.1,2.1)
  mapped_window("door",1,-0.05,0,0,ty)
  local no_host=mapped_window("door",10,-0.05,0,0,ty)
  local base=ccad.run("types_list",{category="door"})[1].id
  local args={mappings={{tag="door",target_category="door",target_type_id=base,size_mode="type"}}}
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=1})
  t.eq(ccad.run("element_get",{id=ccad.run("elements_list",{category="door"})[1].id}).type.id,base)
  t.eq(ccad.run("element_get",{id=no_host}).category,"component")
end
function test_sliding_plan_for_named_and_wide_doors()
  local t=ccad.test
  ccad.run("wall_create",{start={0,0},["end"]={16,0},height=3})
  for i,spec in ipairs({{"3扇推拉门",1.7},{"Unnamed",2.1},{"双开平开门",2.1},{"At threshold",1.8}}) do
    mapped_window("PR-门",1+(i-1)*3,-0.06,0,0,box_type(spec[1],spec[2],0.12,2.1))
  end
  ccad.run("skp_tag_mapper__apply_tag_mapping",{mappings={{tag="PR-门",target_category="door"}}})
  for _,door in ipairs(ccad.run("elements_list",{category="door"})) do
    local def=ccad.run("type_get",{type=door.type}).params.def
    local sliding=door.type:find("推拉",1,true) or door.type:find("Unnamed",1,true)
    if sliding then
      t.ok(def.opening.own_symbol)
      t.eq(#def.items,door.type:find("3扇",1,true) and 4 or 3)
      t.eq(def.items[1].in_plan,false)
      for i=2,#def.items do t.ok(def.items[i].plan_only and def.items[i].in_plan) end
    else t.ok(not def.opening.own_symbol) end
  end
  t.eq(ccad.run("skp_tag_mapper__repair_door_symbols",{}).updated,0)
end
function test_converted_wall_and_column_take_architectural_and_structural_constraints()
  local t=ccad.test
  local upper=ccad.run("levels_list",{})[2].id
  tagged_component(nil,box_type("Architectural",0.22,0.35,2.87),"A-Column")
  tagged_component(nil,box_type("Structural",4,0.24,2.8),"S-Wall")
  local args={mappings={{tag="A-Column",target_category="column",structural=false},
    {tag="S-Wall",target_category="wall",structural=true,layer_index=2}}}
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args).converted,2)
  local col=ccad.run("element_get",{id=ccad.run("elements_list",{category="column"})[1].id})
  local wall=ccad.run("element_get",{id=ccad.run("elements_list",{category="wall"})[1].id})
  t.eq(col.params.structural,false)
  t.eq(col.params.top.Level.level,upper)
  t.near(col.params.top.Level.offset,-0.13,1e-8)
  t.eq(wall.params.structural,true)
  t.eq(wall.params.top.Level.level,upper)
  t.near(wall.params.top.Level.offset,-0.2,1e-8)
end
function test_window_import_after_host_reassigned_from_source_level()
  local t=ccad.test
  local first,upper=table.unpack(ccad.run("levels_list",{}))
  local wall=ccad.run("wall_create",{start={0,0},["end"]={5,0},level=first.id,base_offset=3,height=3}).id
  ccad.run("skp_tag_mapper__apply_levels",{ids={wall},level=upper.id,mode="preserve"})
  t.eq(ccad.run("element_get",{id=wall}).level.id,upper.id)
  mapped_window("Window",1,-0.05,0,3.9,box_type("Upper window",1.2,0.10,1.2))
  local result=ccad.run("skp_tag_mapper__apply_tag_mapping",{mappings={{tag="Window",target_category="window"}}})
  t.eq(result.converted,1)
  local win=ccad.run("element_get",{id=ccad.run("elements_list",{category="window"})[1].id})
  t.eq(win.level.id,upper.id)
  t.near(win.params.sill_height,0.9,1e-8)
end
function test_import_level_controls_both_short_and_tall_walls()
  local t=ccad.test
  local middle=ccad.run("levels_list",{})[2].id
  local upper=ccad.run("level_create",{name="Upper",elevation=7.5}).id
  ccad.run("level_create",{name="Roof",elevation=10})
  local short=tagged_component(middle,box_type("Low parapet",3,0.2,0.5),"Wall")
  ccad.run("element_set",{id=short,params={base_offset=-0.2}})
  tagged_component(middle,box_type("Tall wall",3,0.2,7),"Wall")
  local rule={tag="Wall",target_category="wall",layer_index=2}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",{mappings={rule}})
  for _,row in ipairs(preview.groups.Wall) do t.ok(row.location:find("Upper",1,true)) end
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",{mappings={rule}}).converted,2)
  for i,row in ipairs(ccad.run("elements_list",{category="wall"})) do
    local e=ccad.run("element_get",{id=row.id})
    t.eq(e.level.id,middle)
    t.eq(e.params.top.Level.level,upper)
    t.near(e.params.base_offset,i==1 and -0.2 or 0,1e-8)
    t.near(e.derived.height,i==1 and 0.5 or 7,1e-8)
  end
end
function test_concave_floor_preserves_rotated_boundary_and_top()
  local t=ccad.test
  local footprint={{0,0},{4,0},{4,1},{2,1},{2,3},{0,3}}
  local id=tagged_prism("Polygon slab",footprint)
  ccad.run("element_set",{id=id,params={rotation_deg=90,base_offset=-0.4}})
  local rule={tag="S-Column",target_category="floor",structural=true,layer_index=2}
  local args={mappings={rule}}
  local preview=ccad.run("skp_tag_mapper__preview_tag_mapping",args)
  t.eq(preview.review,0)
  t.ok(preview.groups["S-Column"][1].source:find("6 个边界点",1,true))
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args),{converted=1,deleted=1,review=0})
  local floors=ccad.run("elements_list",{category="floor"})
  t.eq(#floors,1)
  local slab=ccad.run("element_get",{id=floors[1].id})
  t.eq(slab.params.structural,true)
  t.eq(#slab.params.boundary,#footprint)
  for _,point in ipairs(footprint) do
    local found=false
    for _,p in ipairs(slab.params.boundary) do
      if math.abs(p[1]-(4-point[2]))<1e-6 and math.abs(p[2]-(6+point[1]))<1e-6 then found=true end
    end
    t.ok(found)
  end
  t.near(slab.derived.volume,8*3.2,1e-6)
  local level=ccad.run("levels_list",{})[2]
  t.eq(slab.level.id,level.id)
  t.near(level.elevation+slab.params.height_offset,3,1e-8)
end
function test_conversion_undo_restores_source_and_removes_replacement()
  local t=ccad.test
  local source=tagged_component(nil,box_type("SU undo wall",4,0.24,2.8),"Wall")
  local before=ccad.run("element_get",{id=source})
  local args={mappings={{tag="Wall",target_category="wall",layer_index=2}},delete_original=true}
  t.eq(ccad.run("skp_tag_mapper__apply_tag_mapping",args).deleted,1)
  ccad.run("undo",{})
  t.eq(ccad.run("element_get",{id=source}).params,before.params)
  t.eq(#ccad.run("elements_list",{category="wall"}),0)
  t.eq(ccad.run("skp_tag_mapper__preview_tag_mapping",args).review,0)
end
