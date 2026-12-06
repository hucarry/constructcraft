# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    module Loader
      remove_const(:FILES) if const_defined?(:FILES, false)
      FILES = %w[
        features/link/interior.rb
        features/link/sync.rb
        features/link/auto_send.rb
      ].freeze

      remove_const(:MANAGED) if const_defined?(:MANAGED, false)
      MANAGED = %i[Interior Link AutoSend].freeze

      def self.ready?
        !!@ready
      end

      def self.load(root)
        FILES.each do |name|
          path = File.join(root, name)
          raise LoadError, "缺少 ConstructCraft 联动模块：#{name}" unless File.file?(path)

          RubyVM::InstructionSequence.compile_file(path)
        end

        previous = MANAGED.to_h do |name|
          [name, ZuccaConstructCraftLink.const_defined?(name, false) ? ZuccaConstructCraftLink.const_get(name, false) : nil]
        end
        previously_ready = @ready
        ZuccaConstructCraftLink.prepare_reload
        @ready = false
        begin
          clear_modules
          FILES.each { |name| Kernel.load(File.join(root, name)) }
          @ready = true
        rescue StandardError, ScriptError
          clear_modules
          previous.each { |name, value| ZuccaConstructCraftLink.const_set(name, value) if value }
          @ready = previously_ready
          raise
        end
        true
      end

      def self.clear_modules
        MANAGED.each do |name|
          ZuccaConstructCraftLink.send(:remove_const, name) if ZuccaConstructCraftLink.const_defined?(name, false)
        end
      end
      private_class_method :clear_modules
    end
  end
end
