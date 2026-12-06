# encoding: UTF-8
require 'tmpdir'
require 'fileutils'
require 'json'

$LOAD_PATH.unshift(File.join(__dir__, 'support'))
require 'sketchup.rb'
require 'extensions.rb'

$checks = 0
def check(name)
  raise "FAIL: #{name}" unless yield

  $checks += 1
end

def expect_error(name)
  yield
rescue RuntimeError, ArgumentError
  $checks += 1
  return
  raise "FAIL: expected error: #{name}"
end

def fresh_model
  Sketchup.active_model = Sketchup::Model.new
end

project = File.expand_path('..', __dir__)

Dir.mktmpdir('zucca-cc-link-install-') do |temporary|
  FileUtils.cp(File.join(project, 'zucca_constructcraft_link.rb'), temporary)
  FileUtils.cp_r(File.join(project, 'zucca_constructcraft_link'), temporary)
  registration = File.join(temporary, 'zucca_constructcraft_link.rb')
  runtime = File.join(temporary, 'zucca_constructcraft_link')
  main = File.join(runtime, 'main.rb')

  Dir.glob(File.join(temporary, '**/*.rb')).each { |path| RubyVM::InstructionSequence.compile_file(path) }

  fresh_model
  2.times { load registration }
  2.times { load main }

  plugin = SuZucca::ZuccaConstructCraftLink
  check('独立安装位置启动且不重复注册') { Sketchup.extensions.length == 1 && plugin::ROOT == runtime && plugin::Loader.ready? }
  check('版本与名称由注册入口提供') { Sketchup.extensions.first.version == plugin::VERSION && Sketchup.extensions.first.name == 'ConstructCraft 联动' }

  infrastructure = %w[main.rb version.rb core/runtime.rb core/loader.rb core/interface.rb core/plugin_api.rb]
  actual = Dir.glob('**/*.rb', base: runtime) - infrastructure
  check('有序清单包含全部业务文件') { actual.sort == plugin::Loader::FILES.sort }

  commands = plugin::Interface.commands
  check('八个菜单命令存在且插件信息在末尾') { commands.length == 8 && commands.last.title == '插件信息' }
  submenu = UI.menu('Extensions').submenus['ConstructCraft 联动']
  check('重复加载不产生多余菜单项') { submenu && submenu.items == commands }
  check('未创建额外图标目录') { !Dir.exist?(File.join(runtime, 'assets', 'icons')) }
  check('信息页文件存在') { File.file?(File.join(runtime, 'assets', 'ui', 'info.html')) }
  check('重载钩子固定指向本插件入口') { SUHotReload.lifecycle[:entry] == main }

  Sketchup.active_model = nil
  check('无模型时禁用联动命令但保留信息页') do
    commands[0..3].all? { |cmd| cmd.validation.call == MF_GRAYED } && commands.last.validation.call == MF_ENABLED
  end
  fresh_model

  api = plugin::PluginAPI
  check('PluginAPI 身份与命令列表正确') do
    api.id == 'constructcraft_link' &&
      api.commands.map { |c| c[:id] } == %w[publish auto_send tag_rules classify publish_remove publish_as receive info] &&
      api.availability('publish')[:available]
  end

  # Error guards on packet generation
  model = fresh_model
  expect_error('空选区报错') { plugin::Link.packet(model) }

  wall_layer = Sketchup::Layer.new('A-WALL', true)
  untagged = Sketchup::Layer.new('Untagged', true)
  defn = Sketchup::ComponentDefinition.new('Wall01')
  defn.entities.add(Sketchup::Face.new)
  bad_inst = Sketchup::ComponentInstance.new(defn, IDENTITY, untagged)
  model.selection << bad_inst
  expect_error('无支持标签报错') { plugin::Link.packet(model) }

  # Valid wall packet
  model.selection.clear
  wall_tr = Geom::Transformation.translation([39.37007874015748, 0, 0]) # 1m in inches
  wall_inst = Sketchup::ComponentInstance.new(defn, wall_tr, wall_layer)
  model.selection << wall_inst
  pkt = plugin::Link.packet(model)
  check('生成有效 .ccsync 数据包并转换单位为米') do
    pkt[:version] == 1 &&
      pkt[:units] == 'm' &&
      pkt[:items].length == 1 &&
      pkt[:items][0][:kind] == 'wall' &&
      (pkt[:items][0][:position][0] - 1.0).abs < 1e-6 &&
      pkt[:items][0][:pieces].length == 1 &&
      pkt[:items][0][:digest].is_a?(String)
  end

  rm_pkt = plugin::Link.packet(model, true)
  check('生成删除请求数据包') { rm_pkt[:items].empty? && rm_pkt[:removed] == [pkt[:items][0][:path]] }

  # Publish writes .ccsync atomically and records model attributes
  ccsync_path = File.join(temporary, 'out.ccsync')
  UI.savepanel_result = ccsync_path
  check('publish 成功写出 .ccsync 并提交事务') { plugin::Link.publish(false) && File.file?(ccsync_path) && model.events == [:start, :commit] }
  written = JSON.parse(File.read(ccsync_path, encoding: 'UTF-8'))
  check('写出的 .ccsync 内容与模型属性一致') do
    written['model'] == model.get_attribute('ConstructCraft.Link', 'id') &&
      written['revision'].is_a?(Integer) && written['revision'] > 2**31 &&
      written['revision'].to_s == model.get_attribute('ConstructCraft.Link', 'revision')
  end

  future = written['revision'] + 10_000_000_000
  model.set_attribute('ConstructCraft.Link', 'revision', future.to_s)
  check('持久化文本批次后仍递增') { plugin::Link.packet(model)[:revision] == future + 1 }
  model.set_attribute('ConstructCraft.Link', 'revision', 7)
  check('兼容旧整数批次') { plugin::Link.packet(model)[:revision] > 7 }

  UI.savepanel_result = nil
  check('重复发送复用当前模型的路径') { plugin::Link.publish(false) }
  check('取消另存可继续使用原路径') { !plugin::Link.publish(false, choose_path: true) && plugin::Link.publish(false) }
  other = File.join(temporary, 'other.ccsync')
  UI.savepanel_result = other
  check('另存后切换后续同步位置') { plugin::Link.publish(false, choose_path: true) && File.file?(other) }
  # Replace reference group
  skp_path = File.join(temporary, 'cc_ref.skp')
  File.write(skp_path, 'stub-skp')
  old_group = model.entities.add_group
  old_group.owner_entities = model.entities
  old_group.set_attribute('ConstructCraft.Link', 'reference', true)
  old_group.transformation = Geom::Transformation.translation([10, 20, 0])

  new_group = plugin::Link.replace_reference(model, skp_path)
  check('replace_reference 创建新参考组并保留变换') do
    new_group.name == 'ConstructCraft 参考模型' &&
      new_group.get_attribute('ConstructCraft.Link', 'reference') == true &&
      new_group.transformation.origin.to_a == [10.0, 20.0, 0.0] &&
      !old_group.valid?
  end

  model.definitions.fail_load = true
  expect_error('载入失败时中止事务') { plugin::Link.replace_reference(model, skp_path) }
  check('载入失败记录 abort_operation') { model.events.last == :abort }

  # Info dialog lifecycle
  plugin::Interface.show_about
  check('准备重载时关闭已打开的对话框') { plugin.prepare_reload }
end

puts "ConstructCraft Link logic checks passed (#{$checks} checks)."
