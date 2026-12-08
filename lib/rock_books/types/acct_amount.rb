# frozen_string_literal: true

require 'json'
require_relative '../constants'
require_relative '../errors/account_not_found_error'

module RockBooks
  # This class represents an account code and an amount.
  # Journal entries will have multiple instances of these.
  AcctAmount = Struct.new(:date, :code, :amount) do
    # Accepts positional or keyword arguments like a plain Struct, then coerces the amount.
    def initialize(...)
      super
      self[:amount] = amount
    end

    # Coerce amount assignments made via Struct#[]= (by name or index) so they cannot bypass conversion.
    def []=(key, value)
      value = RockBooks.to_decimal(value) if !value.nil? && amount_key?(key)
      super
    end

    def amount=(value)
      self[:amount] = value
    end

    # Amounts are emitted as exact decimal strings (e.g. "12.34") rather than JSON numbers,
    # which consumers would typically parse as binary floats. All other members are emitted as is.
    def to_json(*)
      to_h.merge(amount: amount && RockBooks.format_amount(amount)).to_json(*)
    end

    # True if key refers to the :amount member by name or by (possibly negative) index.
    # Struct#[]= converts any index with to_int (e.g. 2.0), so the same conversion is done here.
    # Derived from members so it stays correct if members are added or reordered.
    private def amount_key?(key)
      case key
      when Symbol, String then key.to_sym == :amount
      else key.respond_to?(:to_int) && members[key.to_int] == :amount
      end
    end

    # Same as constructor except it raises an error if the account code is not in the chart of accounts.
    def self.create_with_chart_validation(date, code, amount, journal_entry_context)
      unless journal_entry_context.chart_of_accounts.include?(code)
        raise AccountNotFoundError.new(code, journal_entry_context)
      end

      new(date, code, amount)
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
