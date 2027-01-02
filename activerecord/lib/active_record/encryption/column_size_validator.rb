# frozen_string_literal: true

module ActiveRecord
  module Encryption
    class ColumnSizeValidator < Validations::LengthValidator # :nodoc:
      def self.kind
        :length
      end
    end
  end
end
