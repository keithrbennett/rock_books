# frozen_string_literal: true

require 'json'
require_relative '../constants'

module RockBooks
  # Represents one computed debit/credit posting (date, account code, signed BigDecimal amount).
  # Derived from a Journal and JournalEntry via Journal#expand_entry.
  AcctAmount = Data.define(:date, :code, :amount)
  class AcctAmount
    def initialize(date: nil, code: nil, amount: nil)
      coerced_amount = amount.nil? ? nil : RockBooks.to_decimal(amount)
      frozen_code = code.is_a?(String) ? code.dup.freeze : code
      super(date: date, code: frozen_code, amount: coerced_amount)
    end

    # Legacy JSON helper kept until Step 5 replaces legacy serialization.
    def to_json(*)
      to_h.merge(amount: amount && RockBooks.format_amount(amount)).to_json(*)
    end

    def self.total_amount(acct_amounts)
      acct_amounts.sum(ZERO, &:amount)
    end

    # Returns a hash whose keys are account codes and values are the totals for those codes.
    # The 'aggregate' in the method name is intended to be a noun, not a verb.
    def self.aggregate_amounts_by_account(acct_amounts)
      acct_amounts.each_with_object(Hash.new(ZERO)) do |acct_amount, by_account|
        by_account[acct_amount.code] += acct_amount.amount
      end
    end

    # Returns the subset of the passed array of acct_amount's that contain the specified account code
    def self.containing_code(acct_amounts, account_code)
      acct_amounts.select { |acct_amount| acct_amount.code == account_code }
    end

    # For the passed array of AcctAmount's, calculate the total for a single account.
    def self.total_amount_for_code(acct_amounts, account_code)
      containing_code(acct_amounts, account_code).sum(ZERO, &:amount)
    end

    def self.filter(acct_amounts, filter)
      acct_amounts.select { |acct_amount| filter.(acct_amount) }
    end
  end
end
