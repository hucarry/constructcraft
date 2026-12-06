# encoding: UTF-8
class SketchupExtension
  attr_accessor :description, :version, :creator, :copyright
  attr_reader :name, :path

  def initialize(name, path)
    @name = name
    @path = path
  end
end
