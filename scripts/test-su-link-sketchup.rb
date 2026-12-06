# Optional native smoke test. Run in a fresh, empty SketchUp session with RubyStartup.
# CC_LINK_SMOKE_DIR is a disposable directory; CC_LINK_ROOT is the repository root.
require 'json'
require 'fileutils'
require 'tmpdir'

UI.start_timer(0, false) do
  dir = ENV.fetch('CC_LINK_SMOKE_DIR')
  begin
    model = Sketchup.active_model
    scratch = File.join(dir, 'empty.skp')
    disposable = model.path.empty? || File.expand_path(model.path) == File.expand_path(scratch)
    raise 'Use a fresh empty SketchUp 2027 model' unless Sketchup.version.to_i == 27 && disposable && model.entities.length.zero?
    entry = File.join(ENV.fetch('CC_LINK_ROOT'), 'custom_dev/sketchup/xhl-constructcraft-link/zucca_constructcraft_link/main.rb')
    2.times { load entry }
    link = SuZucca::ZuccaConstructCraftLink::Link
    add_box = lambda do |parent, name, tag, left, width, depth, height, z|
      group = parent.add_group
      group.name = name
      group.layer = tag == 'Untagged' ? model.layers[0] : model.layers.add(tag)
      x, y, w, d, h, base = [left, 0, width, depth, height, z].map(&:m)
      face = group.entities.add_face([x,y,base],[x+w,y,base],[x+w,y+d,base],[x,y+d,base])
      face.reverse! if face.normal.z < 0
      face.pushpull(h)
      group
    end
    # A flat ceiling with a real inner loop, plus solid finishes in the same selection.
    finishes = model.entities.add_group
    panel = finishes.entities.add_group
    panel.layer = model.layers.add('吊顶')
    planar = lambda { |xy| xy.map { |x,y| [x.m,y.m,2.8.m] } }
    panel.entities.add_face(planar.call([[0,0],[6,0],[6,4],[0,4]]))
    opening = panel.entities.add_face(planar.call([[2,1],[4,1],[4,2],[2,2]]))
    opening.erase!
    add_box.call(finishes.entities,'Floor','地面面层',0,6,4,0.02,0)
    add_box.call(finishes.entities,'Wall finish','墙面饰面',0,6,0.02,2.8,0)
    add_box.call(finishes.entities,'Skirting','踢脚线',0,5.1,0.015,0.1,0)
    model.selection.add(finishes)
    finish_packet = link.packet(model)
    raise 'missing finish categories' unless finish_packet[:items].size == 4
    File.write(File.join(dir,'finishes.ccsync'),JSON.generate(finish_packet))
    model.selection.clear
    finishes.erase!
    # Two kitchen deliveries exercise custom tags, instance overrides and nested ownership.
    kitchen = model.entities.add_group
    kitchen.name = 'Kitchen'
    chair = add_box.call(kitchen.entities,'Chair','Studio Chairs',0,0.5,0.5,0.8,0)
    chair.material = model.materials.add('Oak')
    chair.material.color = Sketchup::Color.new(160,105,60)
    cabinet = add_box.call(kitchen.entities,'Cabinet','柜体',2,1.2,0.6,0.85,0)
    cabinet = cabinet.to_component
    cabinet_entities = cabinet.definition.entities
    sink = add_box.call(cabinet_entities,'Sink','洁具',2.2,0.5,0.4,0.2,0.85)
    cabinet_copy = kitchen.entities.add_instance(cabinet.definition,Geom::Transformation.translation([0,2.m,0]))
    cabinet_copy.layer = cabinet.layer
    fridge = add_box.call(kitchen.entities,'Fridge','Untagged',5,0.7,0.7,1.9,0)
    fridge.set_attribute(link::DICT,'sync_kind','generic')
    model.selection.add(kitchen)
    dialogs = 0
    inputbox = UI.method(:inputbox)
    begin
      UI.define_singleton_method(:inputbox) do |prompts, defaults, *_|
        dialogs += 1
        prompts.zip(defaults).map { |tag, value| tag == 'Studio Chairs' ? '家具' : value }
      end
      kitchen_packet = link.packet(model, false, prompt_tags: true)
      model.set_attribute(link::DICT,'id',kitchen_packet[:model])
      File.write(File.join(dir,'kitchen1.ccsync'),JSON.generate(kitchen_packet))
      raise 'unexpected initial kitchen' unless kitchen_packet[:items].map { |r| r[:kind] }.tally ==
        {'furniture'=>1,'casework'=>2,'plumbing'=>2,'generic'=>1}
      extra = kitchen.entities.add_instance(chair.definition,Geom::Transformation.translation([1.m,0,0]))
      extra.layer = chair.layer
      extra.material = chair.material
      fridge.transform!(Geom::Transformation.translation([0,0.3.m,0]))
      add_box.call(cabinet_entities,'Handle','Untagged',2.4,0.2,0.02,0.04,0.6)
      second = link.packet(model, false, prompt_tags: true)
      raise "mapping dialog count #{dialogs}, expected one" unless dialogs == 1
      raise 'chairs should share a type' unless second[:items].select { |r| r[:kind]=='furniture' }.map { |r| r[:shape_id] }.uniq.size==1
      File.write(File.join(dir,'kitchen2.ccsync'),JSON.generate(second))
    ensure
      UI.define_singleton_method(:inputbox,inputbox)
    end
    model.selection.clear
    kitchen.erase!
    storey = model.definitions.add('Storey')
    wall = add_box.call(storey.entities,'Wall','A-WALL',0,5,0.2,2.8,0)
    door = add_box.call(storey.entities,'Door','A-DOOR',1,0.9,0.2,2.1,0)
    window = add_box.call(storey.entities,'Window','A-WINDOW',3,1,0.2,1.2,0.9)
    lower = model.entities.add_instance(storey, IDENTITY)
    upper = model.entities.add_instance(storey, Geom::Transformation.translation([0,0,3.m]))
    model.selection.add([lower,upper])
    # Use the menu's real publish operation. Only the modal controls are scripted.
    dest = File.join(dir, 'native.ccsync')
    messages = []
    original_savepanel = UI.method(:savepanel)
    original_messagebox = UI.method(:messagebox)
    begin
      selections = 0
      UI.define_singleton_method(:savepanel) { |*_| selections += 1; dest }
      UI.define_singleton_method(:messagebox) { |message, *| messages << message; 1 }
      revisions = 2.times.map do
        raise "publish failed: #{messages.last}" unless link.publish
        revision = JSON.parse(File.read(dest)).fetch('revision')
        raise 'revision not persisted exactly' unless revision.is_a?(Integer) && model.get_attribute(link::DICT, 'revision') == revision.to_s
        revision
      end
      raise 'repeated publish did not advance' unless revisions.last > revisions.first
      remembered = Sketchup.read_default(link::DICT, "send:#{model.get_attribute(link::DICT, 'id')}")
      raise "unexpected picker count #{selections}, remembered #{remembered.inspect}" unless selections == 1
    ensure
      UI.define_singleton_method(:savepanel, original_savepanel)
      UI.define_singleton_method(:messagebox, original_messagebox)
    end
    packet = JSON.parse(File.read(dest), symbolize_names: true)
    raise 'Instance paths are not unique' unless packet[:items].map { |r| r[:path] }.uniq.size == 6
    raise 'Upper placement missing' unless packet[:items].any? { |r| r[:position][2] == 3 }
    raise 'expected six exported items' unless packet[:items].length == 6
    if ENV['CC_LINK_REFERENCE']
      original = model.entities.size
      2.times { link.replace_reference(model,ENV.fetch('CC_LINK_REFERENCE')) }
      raise 'Reference duplicated or source lost' unless model.entities.size == original+1 && lower.valid? && upper.valid?
    end
    auto = SuZucca::ZuccaConstructCraftLink::AutoSend
    model.selection.clear
    raise 'could not enable automatic sending' unless auto.toggle
    FileUtils.cp(dest, File.join(dir, 'baseline.ccsync'))
    before = JSON.parse(File.read(dest))
    model.start_operation('Move test door', true)
    door.transform!(Geom::Transformation.translation([0.3.m, 0, 0]))
    model.commit_operation
    deadline = Time.now + 12
    timer = UI.start_timer(0.3, true) do
      begin
        after = JSON.parse(File.read(dest))
        next if after['revision'] == before['revision'] && Time.now < deadline
        raise 'observer did not publish movement' unless after['revision'] > before['revision']
        changed = after['items'].select { |r| before['items'].any? { |old| old['path']==r['path'] && old['digest']!=r['digest'] } }
        raise 'expected two moved door instances' unless changed.map { |r| r['kind'] } == %w[door door]
        auto.toggle
        raise 'observer still enabled' if auto.active?
        File.write(File.join(dir,'result.txt'),"PASS #{Sketchup.version}")
      rescue StandardError => error
        File.write(File.join(dir,'result.txt'),"FAIL #{error.full_message}")
      ensure
        UI.stop_timer(timer) if File.exist?(File.join(dir,'result.txt'))
      end
    end
  rescue StandardError => e
    File.write(File.join(dir,'result.txt'),"FAIL #{e.full_message}")
  end
end
