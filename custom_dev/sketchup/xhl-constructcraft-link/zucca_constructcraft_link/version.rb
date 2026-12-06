# encoding: UTF-8
module SuZucca
  module ZuccaConstructCraftLink
    remove_const(:VERSION) if const_defined?(:VERSION, false)
    VERSION = '1.4.0'.freeze
  end
end
