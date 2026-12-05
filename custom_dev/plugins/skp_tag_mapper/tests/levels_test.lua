local function element(id)
  return ccad.run("element_get",{id=id})
end

function test_existing_members_rebind_and_follow_project_levels()
  local t=ccad.test
  local levels=ccad.run("levels_list",{})
  local first,upper=levels[1].id,levels[2].id
  local wall=ccad.run("wall_create",{start={0,0},["end"]={5,0},level=first,height=2.85,base_offset=0.1,structural=false}).id
  local window=ccad.run("window_create",{wall=wall,sill=0.8}).id
  local col=ccad.run("column_create",{position={2,4},level=first,structural=true}).id
  ccad.run("element_set",{id=col,params={top="Unconnected",height=2.9}})
  local beam=ccad.run("beam_create",{start={0,5},["end"]={4,5},level=first,top_offset=2.9,end_offset=2.7}).id
  local floor=ccad.run("floor_create",{boundary={{0,0},{5,0},{5,4}},level=first,offset=2.95,structural=true}).id
  local args={mode="preserve",ids={wall,col,beam,floor}}
  t.eq(ccad.run("skp_tag_mapper__preview_levels",args).changed,4)
  t.eq(element(wall).params.top,"Unconnected")
  t.eq(ccad.run("skp_tag_mapper__apply_levels",args).changed,4)
  t.eq(ccad.run("skp_tag_mapper__preview_levels",args).changed,0)
  t.eq(element(wall).params.top.Level.level,upper)
  t.near(element(wall).params.top.Level.offset,-0.05,1e-8)
  t.eq(element(col).params.top.Level.level,upper)
  t.eq(element(beam).level.id,upper)
  t.near(element(beam).params.top_offset,-0.1,1e-8)
  t.near(element(beam).params.end_offset,-0.3,1e-8)
  t.eq(element(floor).level.id,upper)
  t.near(element(floor).params.height_offset,-0.05,1e-8)
  ccad.run("level_set",{level=upper,elevation=3.5})
  t.near(element(wall).derived.height,3.35,1e-8)
  t.near(element(window).params.sill_height,0.8,1e-8)
  t.eq(element(window).params.host,wall)
  local snap={group="structural_column",level=first,top_level=upper,mode="snap",ids={col,wall}}
  t.eq(ccad.run("skp_tag_mapper__apply_levels",snap).changed,1)
  t.near(element(col).params.top.Level.offset,0,1e-8)
  t.near(element(wall).params.top.Level.offset,-0.05,1e-8)
  local bad={ids={wall},mode="snap",level=upper,top_level=first}
  t.eq(ccad.run("skp_tag_mapper__apply_levels",bad).review,1)
  t.eq(element(wall).level.id,first)
end
