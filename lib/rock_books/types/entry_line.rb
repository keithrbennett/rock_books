# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'

module RockBooks
  # One account_code/amount pair as entered on a journal entry line.
  EntryLine = Data.define(:account_code, :amount) do
    def initialize(account_code:, amount:)
      validate_account_code(account_code)
      decimal = normalize_amount(amount)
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

    private def normalize_amount(value)
      if value.is_a?(Float)
        raise Error, "Amount cannot be a Float (#{value.inspect}); use BigDecimal, Integer, or String."
      end

      decimal = case value
      when BigDecimal then value
      when Integer    then BigDecimal(value)
      when String
        unless PLAIN_DECIMAL_REGEX.match?(value)
          raise Error, "Invalid amount string #{value.inspect}."
        end

        BigDecimal(value)
      else
        raise Error, "Invalid amount #{value.inspect} (#{value.class})."
      end

      raise Error, "Amount must be finite: #{value.inspect}." unless decimal.finite?

      unless decimal.round(2) == decimal
        raise Error, "Amount '#{value}' has more than 2 decimal places."
      end

      decimal.zero? ? ZERO : decimal
    end
  end
end
