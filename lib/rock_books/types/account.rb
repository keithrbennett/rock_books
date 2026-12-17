# frozen_string_literal: true

require_relative '../errors/error'
require_relative 'account_type'

module RockBooks
  # Represents an account in a ChartOfAccounts.
  Account = Data.define(:code, :type, :name)
  class Account
    # word chars (letters, numbers, underscores), hyphens, periods
    PERMITTED_CODE_CHAR_REGEX = /\A[\w\-.]+\z/

    def initialize(code:, type:, name:)
      validate_code(code)
      validate_type(type)
      validate_name(name)
      super(code: code.dup.freeze, type: type, name: name.dup.freeze)
    end

    def to_h
      {
        'code' => code,
        'type' => type.to_s,
        'name' => name,
      }
    end

    private def validate_code(code)
      unless code.is_a?(String) && PERMITTED_CODE_CHAR_REGEX.match?(code)
        raise Error, "Code {#{code}} may only contain letters, numbers, underscores, hyphens, and periods."
      end
    end

    private def validate_type(type)
      unless type.is_a?(Symbol) && AccountType.symbol_to_type(type)
        raise Error, "Account type #{type.inspect} is not valid. " \
          "Must be one of: #{AccountType::SYMBOL_TO_TYPE.keys.join(', ')}."
      end
    end

    private def validate_name(name)
      unless name.is_a?(String) && !name.strip.empty? && !/[\r\n]/.match?(name)
        raise Error, "Account name #{name.inspect} must be a non-empty single-line string."
      end
    end
  end
end
