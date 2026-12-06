# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    module Interface
      class << self
        def definitions
          [
            [:publish, '发送所选构件…', '联动', -> { Link.publish(false) }, '将选区中带建筑或结构标签的构件导出为 .ccsync 同步批次。'],
            [:auto_send, '自动发送模型更新', '联动', -> { AutoSend.toggle }, '编辑完成后发送当前模型中带支持标签的可见构件；再次点击关闭。'],
            [:tag_rules, '标签映射…', '联动', -> { Interior.configure }, '按当前模型的标签批量指定 CC 类别。'],
            [:classify, '设置所选构件类别…', '联动', -> { Interior.classify_selection }, '单独指定组或组件的同步类别。'],
            [:publish_remove, '发送选中构件的删除请求…', '联动', -> { Link.publish(true) }, '将选区构件标记为删除请求并导出 .ccsync 同步批次。'],
            [:publish_as, '另存同步文件…', '联动', -> { Link.publish(false, choose_path: true) }, '更换当前模型后续发送使用的同步文件。'],
            [:receive, '更新 CC 参考模型…', '联动', -> { Link.receive }, '从 ConstructCraft 导出的 .skp 文件更新当前模型中的 CC 参考组。'],
            [:info, '插件信息', '关于', -> { Interface.show_about }, '查看 ConstructCraft 联动功能说明与版本号。']
          ]
        end

        def enabled?(id = nil)
          return Loader.ready? if id == :info

          Loader.ready? && !Sketchup.active_model.nil?
        end

        def run(id)
          raise ArgumentError, 'ConstructCraft 联动尚未加载成功。' unless Loader.ready?

          entry = definitions.find { |item| item.first == id }
          raise ArgumentError, "未知联动命令：#{id}" unless entry

          entry[3].call
        rescue StandardError => error
          UI.messagebox("ConstructCraft 联动：#{error.message}")
          false
        end

        def command(entry)
          id, title, _group, _action, status = entry
          @commands ||= {}
          value = @commands[id] ||= UI::Command.new(title) { Interface.run(id) }
          value.tooltip = title
          value.status_bar_text = status
          value.set_validation_proc do
            next MF_GRAYED unless Interface.enabled?(id)
            id == :auto_send && AutoSend.active? ? MF_CHECKED : MF_ENABLED
          end
          value
        end

        def install
          @menu ||= UI.menu('Extensions').add_submenu('ConstructCraft 联动')
          @installed ||= []
          definitions.each do |entry|
            value = command(entry)
            next if @installed.include?(entry.first)

            @menu.add_item(value)
            @installed << entry.first
          end
          @menu
        end

        def commands
          definitions.map { |entry| command(entry) }
        end

        def show_about
          if defined?(UI::HtmlDialog)
            if @about_dialog && @about_dialog.visible?
              @about_dialog.bring_to_front
              return true
            end
            path = File.join(ROOT, 'assets', 'ui', 'info.html')
            if File.file?(path)
              html = File.read(path, encoding: 'UTF-8').gsub('{{VERSION}}', VERSION)
              dlg = UI::HtmlDialog.new(
                dialog_title: "ConstructCraft 联动 v#{VERSION}",
                preferences_key: 'ZuccaConstructCraftLink.InfoDialog',
                scrollable: true,
                resizable: true,
                width: 520,
                height: 360,
                style: UI::HtmlDialog::STYLE_DIALOG
              )
              dlg.set_html(html)
              dlg.show
              @about_dialog = dlg
              return true
            end
          end
          UI.messagebox("ConstructCraft 联动 v#{VERSION}\n将选区同步到 ConstructCraft，并更新当前模型中的 CC 参考组。")
        end

        def dispose_dialogs
          return unless @about_dialog

          @about_dialog.close rescue nil
          @about_dialog = nil
        end
      end
    end
  end
end
