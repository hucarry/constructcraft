# encoding: UTF-8
require 'sketchup.rb'

module SuZucca
  module ZuccaConstructCraftLink
    ROOT = File.expand_path(__dir__).freeze unless const_defined?(:ROOT, false)
  end
end

root = SuZucca::ZuccaConstructCraftLink::ROOT
load File.join(root, 'version.rb')
load File.join(root, 'core', 'runtime.rb')
load File.join(root, 'core', 'loader.rb')
SuZucca::ZuccaConstructCraftLink::Loader.load(root)
load File.join(root, 'core', 'interface.rb')
SuZucca::ZuccaConstructCraftLink::Interface.install

if defined?(::SUHotReload) && ::SUHotReload.respond_to?(:register_lifecycle)
  ::SUHotReload.register_lifecycle(
    entry: File.expand_path(__FILE__),
    cleanup: ->(_state) { SuZucca::ZuccaConstructCraftLink.prepare_reload }
  )
end
load File.join(__dir__, 'core', 'plugin_api.rb') # Standalone PluginAPI
