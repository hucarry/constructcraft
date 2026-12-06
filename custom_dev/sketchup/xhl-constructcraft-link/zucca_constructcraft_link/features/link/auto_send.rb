# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    module AutoSend
      extend self

      class Observer < Sketchup::ModelObserver
        def onTransactionCommit(model)
          AutoSend.schedule(model)
        end
        alias onTransactionUndo onTransactionCommit
        alias onTransactionRedo onTransactionCommit

        def onDeleteModel(_model)
          AutoSend.stop
        end
      end

      def active?
        @model && @model == Sketchup.active_model
      end

      def toggle
        if active?
          stop
          Sketchup.status_text = 'SU 自动发送已关闭'
          return true
        end
        stop
        model = Sketchup.active_model
        return false unless Link.publish(false, whole_model: true)

        @model = model
        @source = model.get_attribute(Link::DICT, 'id')
        @path = Sketchup.read_default(Link::DICT, "send:#{@source}")
        @revision = Integer(model.get_attribute(Link::DICT, 'revision'))
        @observer = Observer.new
        model.add_observer(@observer)
        Sketchup.status_text = "SU 自动发送已开启：#{@path}"
        true
      end

      def schedule(model)
        return unless @model && model == @model
        UI.stop_timer(@timer) if @timer
        @timer = UI.start_timer(0.45, false) do
          @timer = nil
          flush(model)
        end
      end

      def flush(model)
        return unless model == @model
        return stop unless active?
        raise '模型的联动标识已改变，请重新开启自动发送' unless model.get_attribute(Link::DICT, 'id') == @source
        packet = Link.packet(model, whole_model: true)
        signature = packet[:items].map { |row| [row[:path], row[:digest]] }.sort
        return if signature == @signature
        packet[:revision] = [packet[:revision], @revision + 1].max
        Tempfile.create(['.cc-auto-', '.tmp'], File.dirname(@path)) do |f|
          f.binmode
          f.write(JSON.generate(packet))
          f.close
          File.rename(f.path, @path)
        end
        @revision = packet[:revision]
        @signature = signature
        Sketchup.status_text = "已自动发送 #{signature.length} 个构件"
      rescue StandardError => error
        stop
        UI.messagebox("自动发送已暂停：#{error.message}")
      end

      def stop
        UI.stop_timer(@timer) if @timer
        model, observer = @model, @observer
        @model = @observer = @timer = @signature = nil
        model.remove_observer(observer) if model && model.valid? && observer
      end
    end
  end
end
