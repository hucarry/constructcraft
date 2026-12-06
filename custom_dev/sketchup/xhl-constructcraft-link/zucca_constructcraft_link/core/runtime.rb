# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    def self.prepare_reload
      AutoSend.stop if const_defined?(:AutoSend, false)
      Interface.dispose_dialogs if const_defined?(:Interface, false) && Interface.respond_to?(:dispose_dialogs)
      true
    end
  end
end
