# encoding: UTF-8
MF_ENABLED = 0
MF_GRAYED = 1

module Geom
  class Vector3d
    attr_reader :x, :y, :z

    def initialize(x = 0.0, y = 0.0, z = 0.0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def cross(other)
      Vector3d.new(
        @y * other.z - @z * other.y,
        @z * other.x - @x * other.z,
        @x * other.y - @y * other.x
      )
    end

    def dot(other)
      @x * other.x + @y * other.y + @z * other.z
    end

    def to_a
      [@x, @y, @z]
    end
  end

  class Point3d
    attr_reader :x, :y, :z

    def initialize(x = 0.0, y = 0.0, z = 0.0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def transform(tr)
      tr.transform_point(self)
    end

    def to_a
      [@x, @y, @z]
    end
  end

  class Transformation
    attr_reader :matrix

    def initialize(matrix = nil)
      @matrix = matrix || [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, 0.0, 1.0]
      ]
    end

    def self.translation(vec)
      x, y, z = vec.to_a
      new([
        [1.0, 0.0, 0.0, x.to_f],
        [0.0, 1.0, 0.0, y.to_f],
        [0.0, 0.0, 1.0, z.to_f],
        [0.0, 0.0, 0.0, 1.0]
      ])
    end

    def self.rotation(_origin, _axis, angle)
      c = Math.cos(angle)
      s = Math.sin(angle)
      new([
        [c, -s, 0.0, 0.0],
        [s,  c, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, 0.0, 1.0]
      ])
    end

    def *(other)
      res = Array.new(4) { Array.new(4, 0.0) }
      4.times do |i|
        4.times do |j|
          res[i][j] = (0..3).sum { |k| @matrix[i][k] * other.matrix[k][j] }
        end
      end
      Transformation.new(res)
    end

    def transform_point(pt)
      x = @matrix[0][0] * pt.x + @matrix[0][1] * pt.y + @matrix[0][2] * pt.z + @matrix[0][3]
      y = @matrix[1][0] * pt.x + @matrix[1][1] * pt.y + @matrix[1][2] * pt.z + @matrix[1][3]
      z = @matrix[2][0] * pt.x + @matrix[2][1] * pt.y + @matrix[2][2] * pt.z + @matrix[2][3]
      Point3d.new(x, y, z)
    end

    def xaxis
      Vector3d.new(@matrix[0][0], @matrix[1][0], @matrix[2][0])
    end

    def yaxis
      Vector3d.new(@matrix[0][1], @matrix[1][1], @matrix[2][1])
    end

    def zaxis
      Vector3d.new(@matrix[0][2], @matrix[1][2], @matrix[2][2])
    end

    def origin
      Point3d.new(@matrix[0][3], @matrix[1][3], @matrix[2][3])
    end

    def inverse
      # Rigid body inverse (orthonormal 3x3 + translation)
      r = [
        [@matrix[0][0], @matrix[1][0], @matrix[2][0]],
        [@matrix[0][1], @matrix[1][1], @matrix[2][1]],
        [@matrix[0][2], @matrix[1][2], @matrix[2][2]]
      ]
      tx, ty, tz = @matrix[0][3], @matrix[1][3], @matrix[2][3]
      itx = -(r[0][0] * tx + r[0][1] * ty + r[0][2] * tz)
      ity = -(r[1][0] * tx + r[1][1] * ty + r[1][2] * tz)
      itz = -(r[2][0] * tx + r[2][1] * ty + r[2][2] * tz)
      Transformation.new([
        [r[0][0], r[0][1], r[0][2], itx],
        [r[1][0], r[1][1], r[1][2], ity],
        [r[2][0], r[2][1], r[2][2], itz],
        [0.0, 0.0, 0.0, 1.0]
      ])
    end
  end
end

ORIGIN = Geom::Point3d.new(0, 0, 0)
Z_AXIS = Geom::Vector3d.new(0, 0, 1)
IDENTITY = Geom::Transformation.new

module Sketchup
  class ModelObserver; end
  class << self
    attr_accessor :status_text
    def read_default(section, key)
      (@defaults ||= {})[[section, key]]
    end
    def write_default(section, key, value)
      (@defaults ||= {})[[section, key]] = value
    end
  end
  class Layer
    attr_accessor :name, :visible

    def initialize(name = 'Untagged', visible = true)
      @name = name
      @visible = visible
    end

    def visible?
      @visible
    end
  end

  class MeshStub
    attr_reader :points, :polygons

    def initialize(points, polygons)
      @points = points
      @polygons = polygons
    end

    def count_points
      @points.length
    end
  end

  class Drawingelement
    attr_accessor :layer, :hidden, :material
    attr_reader :persistent_id

    def initialize(layer = Layer.new, hidden = false)
      @layer = layer
      @hidden = hidden
      @attributes = {}
      @valid = true
      @persistent_id = Drawingelement.next_id
    end

    def self.next_id
      @next_id = (@next_id || 0) + 1
    end

    def hidden?
      @hidden
    end

    def valid?
      @valid
    end

    def erase!
      @valid = false
    end

    def get_attribute(dict, key, default = nil)
      (@attributes[dict] || {}).fetch(key, default)
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end
  end

  class Face < Drawingelement
    def initialize(points = nil, polygons = nil)
      super()
      @points = points || [
        Geom::Point3d.new(0, 0, 0),
        Geom::Point3d.new(10, 0, 0),
        Geom::Point3d.new(10, 10, 0)
      ]
      @polygons = polygons || [[1, 2, 3]]
    end

    def mesh(_flags = 0)
      MeshStub.new(@points, @polygons)
    end
  end

  class Entities
    include Enumerable

    def initialize
      @items = []
    end

    def each(&block)
      @items.each(&block)
    end

    def add(entity)
      @items << entity
      entity
    end

    def add_group
      g = Group.new
      @items << g
      g
    end

    def add_instance(definition, tr = IDENTITY)
      inst = ComponentInstance.new(definition, tr)
      @items << inst
      inst
    end

    def delete(entity)
      @items.delete(entity)
    end

    def to_a
      @items.dup
    end
  end

  class ComponentDefinition
    attr_accessor :name
    attr_reader :entities

    def initialize(name = 'Def')
      @name = name
      @entities = Entities.new
    end
  end

  class ComponentInstance < Drawingelement
    attr_reader :definition
    attr_accessor :transformation, :name

    def initialize(definition = ComponentDefinition.new, transformation = IDENTITY, layer = Layer.new)
      super(layer, false)
      @definition = definition
      @transformation = transformation
      @name = ''
    end
  end

  class Group < ComponentInstance
    def entities
      definition.entities
    end

    def erase!
      super
      @owner_entities&.delete(self)
    end

    attr_accessor :owner_entities
  end

  class DefinitionList
    attr_accessor :fail_load

    def load(path)
      return nil if @fail_load || !File.file?(path)

      ComponentDefinition.new(File.basename(path, '.skp'))
    end
  end

  class Model
    def layers = [Layer.new('Untagged', true)]
    attr_reader :selection, :entities, :definitions, :events
    attr_accessor :active_path, :edit_transform

    def initialize
      @selection = []
      @entities = Entities.new
      @definitions = DefinitionList.new
      @active_path = nil
      @edit_transform = IDENTITY
      @attributes = {}
      @events = []
    end

    def get_attribute(dict, key, default = nil)
      (@attributes[dict] || {}).fetch(key, default)
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end

    def start_operation(_name, _disable_ui = true)
      @events << :start
      true
    end

    def commit_operation
      @events << :commit
      true
    end

    def abort_operation
      @events << :abort
      true
    end
  end

  class << self
    attr_accessor :active_model

    def extensions
      @extensions ||= []
    end

    def register_extension(extension, _load_on_start = true)
      extensions << extension unless extensions.include?(extension)
      true
    end
  end
end

module UI
  class Command
    attr_accessor :tooltip, :status_bar_text, :validation
    attr_reader :title

    def initialize(title, &action)
      @title = title
      @action = action
    end

    def set_validation_proc(&block)
      @validation = block
    end

    def call
      @action.call
    end
  end

  class Menu
    attr_reader :items, :submenus

    def initialize
      @items = []
      @submenus = {}
    end

    def add_submenu(name)
      @submenus[name] ||= Menu.new
    end

    def add_item(item = nil, &block)
      @items << (item || block)
    end
  end

  class HtmlDialog
    STYLE_DIALOG = 0
    attr_reader :html, :options
    attr_accessor :visible

    def initialize(options = {})
      @options = options
      @visible = false
    end

    def set_html(html)
      @html = html
    end

    def show
      @visible = true
    end

    def visible?
      @visible
    end

    def bring_to_front; end

    def close
      @visible = false
    end
  end

  class << self
    attr_accessor :savepanel_result, :openpanel_result
    attr_reader :messages

    def menu(name = 'Extensions')
      @menus ||= {}
      @menus[name] ||= Menu.new
    end

    def savepanel(_title, _dir = nil, _filename = nil)
      @savepanel_result
    end

    def openpanel(_title, _dir = nil, _filter = nil)
      @openpanel_result
    end

    def messagebox(text)
      @messages ||= []
      @messages << text
      1
    end
  end
end

module SUHotReload
  class << self
    attr_reader :lifecycle

    def register_lifecycle(payload)
      @lifecycle = payload
    end
  end
end
