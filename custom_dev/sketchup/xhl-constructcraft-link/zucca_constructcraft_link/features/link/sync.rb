# encoding: UTF-8
require 'json'
require 'digest'
require 'fileutils'
require 'securerandom'
require 'tempfile'

module SuZucca
  module ZuccaConstructCraftLink
    module Link
      extend self

      DICT = 'ConstructCraft.Link'.freeze
      MAX_INSTANCES = 20_000
      MAX_VERTICES = 150_000
      TAGS = {
        'A-WALL' => 'wall', 'S-WALL' => 'wall', '墙' => 'wall', '墙体' => 'wall',
        'A-DOOR' => 'door', '门' => 'door', 'A-WINDOW' => 'window', 'A-WIN' => 'window', '窗' => 'window',
        'A-FLOOR' => 'floor', 'S-FLOOR' => 'floor', 'S-SLAB' => 'floor', '楼板' => 'floor',
        'S-COL' => 'column', '柱' => 'column', 'S-BEAM' => 'beam', '梁' => 'beam'
      }.freeze

      def instance?(entity)
        entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
      end

      def category(entity, rules)
        entity.get_attribute(DICT, 'sync_kind') || Interior.resolved(entity.layer.name, rules)
      end

      # The instance frame carries only horizontal rotation and translation. Bake scales,
      # reflections, tilt and the complete nested transform into the vertices in meters.
      def visit(entities, transform, path, owner, records, budget, remove, inherited_material = nil)
        raise '模型嵌套超过 48 层' if path.length > 48

        entities.each do |entity|
          next if entity.hidden? || !entity.layer.visible?

          if instance?(entity)
            next if entity.get_attribute(DICT, 'reference')

            budget[:instances] += 1
            raise '请分批发送选区' if budget[:instances] > MAX_INSTANCES

            nested = path + [entity.persistent_id.to_s]
            world = transform * entity.transformation
            kind = category(entity, budget[:rules])
            next if kind == 'ignore'
            if !kind && budget[:unknown] && entity.layer != budget[:untagged]
              budget[:unknown][entity.layer.name] = true
            end
            kind = nil if kind == 'container'
            target = owner
            if kind
              x = world.xaxis
              angle = Math.atan2(x.y, x.x)
              frame = Geom::Transformation.translation(world.origin.to_a) *
                      Geom::Transformation.rotation(ORIGIN, Z_AXIS, angle)
              row = {
                path: nested.join('.'),
                kind: kind,
                name: entity.definition.name,
                tag: entity.layer.name,
                position: world.origin.to_a.map { |v| (v.to_f * 0.0254).round(9) },
                rotation: (angle * 180 / Math::PI).round(9),
                pieces: []
              }
              row[:definition] = entity.definition.persistent_id.to_s if Interior::KINDS.include?(kind)
              records << row
              target = { row: row, inverse: frame.inverse, pieces_by_color: {} }
            end
            visit(entity.definition.entities, world, nested, target, records, budget, remove, entity.material || inherited_material)
          elsif owner && !remove && entity.is_a?(Sketchup::Face)
            mesh = entity.mesh(0)
            budget[:vertices] += mesh.count_points
            raise '选区网格过大，请分批发送' if budget[:vertices] > MAX_VERTICES

            local = owner[:inverse] * transform
            vertices = mesh.points.map do |point|
              point.transform(local).to_a.map do |v|
                n = (v.to_f * 0.0254).round(9)
                n.zero? ? 0.0 : n
              end
            end
            mirrored = local.xaxis.cross(local.yaxis).dot(local.zaxis) < 0
            faces = mesh.polygons.map do |polygon|
              indices = polygon.map { |i| i.abs - 1 }
              mirrored ? indices.reverse : indices
            end
            rgb = nil
            if Interior::KINDS.include?(owner[:row][:kind]) && (material = entity.material || inherited_material)
              color = material.color
              rgb = [color.red, color.green, color.blue]
            end
            piece = owner[:pieces_by_color][rgb] ||= begin
              entry = { vertices: [], faces: [] }
              entry[:color] = rgb if rgb
              owner[:row][:pieces] << entry
              entry
            end
            offset = piece[:vertices].length
            piece[:vertices].concat(vertices)
            faces.each { |f| piece[:faces] << f.map { |i| i + offset } }
          end
        end
      end

      def packet(model, remove = false, whole_model: false, prompt_tags: false)
        raise '请先选中带标签的组或组件，或选中包含它们的楼层组。' if !whole_model && model.selection.empty?

        active = whole_model ? [] : (model.active_path || [])
        raise '请在原模型中选择构件。' if active.any? { |e| e.get_attribute(DICT, 'reference') }

        records = []
        rules = Interior.rules(model)
        unknown = {} if prompt_tags
        visit(whole_model ? model.entities : model.selection, whole_model ? IDENTITY : model.edit_transform,
              active.map { |e| e.persistent_id.to_s }, nil, records,
              { instances: 0, vertices: 0, rules: rules, unknown: unknown, untagged: prompt_tags && model.layers[0] }, remove)
        if unknown && !unknown.empty?
          return unless Interior.edit_rules(model, unknown.keys.sort, rules)
          return packet(model, remove, whole_model: whole_model)
        end
        records.reject! { |row| Interior::KINDS.include?(row[:kind]) && row[:pieces].empty? } unless remove
        raise '请先用「标签映射」或「设置所选构件类别」指定需要同步的构件。' if records.empty? && !whole_model

        unless remove
          records.each do |row|
            if row[:definition]
              row[:shape_id] = Digest::SHA256.hexdigest(JSON.generate([row[:kind], row[:definition], row[:pieces]]))
            end
            row[:digest] = Digest::SHA256.hexdigest(JSON.generate(row))
          end
        end
        {
          version: 1,
          units: 'm',
          model: model.get_attribute(DICT, 'id') || SecureRandom.uuid,
          revision: [(Time.now.to_r * 1_000_000).to_i, Integer(model.get_attribute(DICT, 'revision', 0)) + 1].max,
          items: remove ? [] : records,
          removed: remove ? records.map { |r| r[:path] } : []
        }
      end

      def publish(remove = false, choose_path: false, whole_model: false)
        model = Sketchup.active_model
        data = packet(model, remove, whole_model: whole_model, prompt_tags: !remove)
        return false unless data
        key = "send:#{data[:model]}"
        previous = Sketchup.read_default(DICT, key)
        previous = nil unless previous.is_a?(String) && File.extname(previous).casecmp?('.ccsync')
        dest = previous
        if choose_path || !dest || !File.directory?(File.dirname(dest))
          dest = UI.savepanel('发送至 ConstructCraft', previous && File.dirname(previous),
                              previous ? File.basename(previous) : 'su-selection.ccsync')
        end
        return false unless dest

        dest = File.expand_path(dest)
        dest += '.ccsync' unless File.extname(dest).casecmp?('.ccsync')
        # A complete packet is visible to the other application only after the rename.
        Tempfile.create(['.cc-sync-', '.tmp'], File.dirname(dest)) do |f|
          f.binmode
          f.write(JSON.generate(data))
          f.close
          model.start_operation('ConstructCraft 同步批次', true)
          begin
            model.set_attribute(DICT, 'id', data[:model])
            # Windows SketchUp integer attributes are limited to a C long. Keep the wire value numeric.
            model.set_attribute(DICT, 'revision', data[:revision].to_s)
            File.rename(f.path, dest)
            model.commit_operation
          rescue StandardError
            model.abort_operation
            raise
          end
        end
        Sketchup.write_default(DICT, key, dest)
        AutoSend.stop if AutoSend.active? && (!whole_model || choose_path)
        Sketchup.status_text = "已发送至 #{dest}"
        true
      rescue StandardError => e
        UI.messagebox(e.message)
        false
      end

      def replace_reference(model, path)
        raise '请先退出组或组件编辑模式。' if model.active_path

        old = model.entities.grep(Sketchup::Group).select { |g| g.get_attribute(DICT, 'reference') == true }
        raise '存在多个 CC 参考组，请先保留一个。' if old.length > 1

        model.start_operation('更新 ConstructCraft 参考模型', true)
        begin
          # Distinct paths force SketchUp to load fresh geometry when a file was overwritten.
          definition = nil
          Tempfile.create(['cc-reference-', '.skp']) do |tmp|
            tmp.close
            FileUtils.copy_file(path, tmp.path)
            definition = model.definitions.load(tmp.path)
          end
          raise '无法载入参考文件' unless definition

          group = model.entities.add_group
          group.entities.add_instance(definition, IDENTITY)
          group.transformation = old.first.transformation unless old.empty?
          group.name = 'ConstructCraft 参考模型'
          group.set_attribute(DICT, 'reference', true)
          old.first.erase! unless old.empty?
          model.commit_operation
          group
        rescue StandardError
          model.abort_operation
          raise
        end
      end

      def receive
        path = UI.openpanel('读取 CC 导出的参考模型', nil, 'SketchUp (*.skp)|*.skp||')
        return false unless path

        replace_reference(Sketchup.active_model, path)
        true
      rescue StandardError => e
        UI.messagebox(e.message)
        false
      end
    end
  end
end
