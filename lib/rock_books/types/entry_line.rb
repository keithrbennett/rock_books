# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'

module RockBooks
  # One account_code/amount pair as entered on a journal entry line.
  EntryLine = Data.define(:account_code, :amount)
  class EntryLine
    def initialize(account_code:, amount:)
      validate_account_code(account_code)
      decimal = RockBooks.normalize_exact_amount(amount)
      super(account_code: account_code.dup.freeze, amount: decimal)
    end

    def to_h
      {
        'account_code' => account_code,
        'amount'       => RockBooks.format_amount(amount),
      }
    end

    private def validate_account_code(code)
      unless code.is_a?(String) && !code.empty? && /\A\S+\z/.match?(code) && !/[[:cntrl:]]/.match?(code)
        raise Error, "Entry line account_code #{code.inspect} must be a non-empty string without whitespace."
      end
    end
  end
end
