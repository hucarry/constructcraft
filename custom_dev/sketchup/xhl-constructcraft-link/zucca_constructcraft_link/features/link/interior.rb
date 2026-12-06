# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    module Interior
      extend self

      LABELS = {'container'=>'仅遍历子构件','generic'=>'通用组件','furniture'=>'家具','casework'=>'柜体',
                'plumbing'=>'卫浴洁具','lighting'=>'灯具','electrical'=>'电气设备','wall'=>'墙','floor'=>'楼板',
                'column'=>'柱','beam'=>'梁','door'=>'门','window'=>'窗','ignore'=>'忽略整组',
                'ceiling_finish'=>'吊顶','floor_finish'=>'地面面层','wall_finish'=>'墙面饰面','skirting'=>'踢脚线'}.freeze
      DEFAULTS = {'家具'=>'furniture','活动家具'=>'furniture','F-FURN'=>'furniture',
                  '柜体'=>'casework','定制柜'=>'casework','全屋定制'=>'casework','F-CASE'=>'casework',
                  '洁具'=>'plumbing','卫浴'=>'plumbing','P-FIXT'=>'plumbing',
                  '灯具'=>'lighting','E-LITE'=>'lighting','开关插座'=>'electrical','E-POWER'=>'electrical',
                  '吊顶'=>'ceiling_finish','A-CLNG'=>'ceiling_finish','地面面层'=>'floor_finish','A-FLOR-FIN'=>'floor_finish',
                  '墙面饰面'=>'wall_finish','A-WALL-FIN'=>'wall_finish','踢脚线'=>'skirting','A-BASE'=>'skirting'}.freeze
      KINDS = %w[furniture casework plumbing lighting electrical generic ceiling_finish floor_finish wall_finish skirting].freeze

      def rules(model)
        JSON.parse(model.get_attribute(Link::DICT, 'tag_rules', '{}'))
      end

      def resolved(tag, rules)
        rules[tag] || Link::TAGS[tag.upcase] || DEFAULTS[tag.upcase]
      end

      def edit_rules(model, names, existing)
        updated = existing.dup
        names.each_slice(12) do |page|
          choices = Array.new(page.size, LABELS.values.join('|'))
          defaults = page.map { |tag| LABELS.fetch(resolved(tag, updated) || 'container') }
          answer = UI.inputbox(page, defaults, choices, '标签映射 · 当前模型')
          return false unless answer
          page.zip(answer).each { |tag, label| updated[tag] = LABELS.key(label) }
        end
        model.start_operation('保存 CC 标签映射', true)
        begin
          model.set_attribute(Link::DICT, 'tag_rules', JSON.generate(updated))
          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
        true
      end

      def configure
        model = Sketchup.active_model
        names = model.layers.map(&:name) - [model.layers[0].name]
        return UI.messagebox('当前模型只有未标记图层。可用「设置所选构件类别」。') if names.empty?
        edit_rules(model, names.sort, rules(model))
      end

      def classify_selection
        model = Sketchup.active_model
        instances = model.selection.select { |entity| Link.instance?(entity) }
        raise '请先选择一个或多个组、组件实例' if instances.empty?
        labels = ['跟随标签'] + LABELS.values
        answer = UI.inputbox(['同步类别'], ['家具'], [labels.join('|')], '设置所选构件类别')
        return false unless answer
        model.start_operation('设置 CC 构件类别', true)
        begin
          instances.each do |instance|
            if answer.first == labels.first
              instance.delete_attribute(Link::DICT, 'sync_kind')
            else
              instance.set_attribute(Link::DICT, 'sync_kind', LABELS.key(answer.first))
            end
          end
          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
        true
      end
    end
  end
end
