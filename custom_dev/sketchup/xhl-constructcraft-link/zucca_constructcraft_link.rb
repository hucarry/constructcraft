# encoding: UTF-8
require 'sketchup.rb'
require 'extensions.rb'

module SuZucca
  module ZuccaConstructCraftLink
    unless @extension
      load File.join(__dir__, 'zucca_constructcraft_link', 'version.rb')
      @extension = SketchupExtension.new('ConstructCraft 联动', 'zucca_constructcraft_link/main')
      @extension.description = '将选区同步到 ConstructCraft，并更新当前模型中的 CC 参考组。'
      @extension.version = VERSION
      @extension.creator = 'ConstructCraft / 栖葫'
      @extension.copyright = '2026 ConstructCraft / 栖葫'
      Sketchup.register_extension(@extension, true)
    end
  end
end
