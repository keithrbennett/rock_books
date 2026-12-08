# frozen_string_literal: true

require_relative '../errors/account_not_found_error'

module RockBooks
  # This class represents an account code and an amount.
  # Journal entries will have multiple instances of these.
  AcctAmount = Struct.new(:date, :code, :amount) do
    # Same as constructor except it raises an error if the account code is not in the chart of accounts.
    def self.create_with_chart_validation(date, code, amount, journal_entry_context)
      unless journal_entry_context.chart_of_accounts.include?(code)
        raise AccountNotFoundError.new(code, journal_entry_context)
      end

      new(date, code, amount)
    end

    def self.total_amount(acct_amounts)
      acct_amounts.inject(0) { |sum, acct_amount| sum + acct_amount.amount }
    end

    # Returns a hash whose keys are account codes and values are the totals for those codes.
    # The 'aggregate' in the method name is intended to be a noun, not a verb.
    def self.aggregate_amounts_by_account(acct_amounts)
      totals = acct_amounts.each_with_object(Hash.new(0)) do |acct_amount, by_account|
        by_account[acct_amount.code] += acct_amount.amount
      end
      totals.each do |code, amount|
        totals[code] = amount.round(2)
      end
    end

    # Returns the subset of the passed array of acct_amount's that contain the specified account code
    def self.containing_code(acct_amounts, account_code)
      acct_amounts.select { |acct_amount| acct_amount.code == account_code }
    end

    # For the passed array of AcctAmount's, calculate the total for a single account.
    def self.total_amount_for_code(acct_amounts, account_code)
      containing_code(acct_amounts, account_code)
        .map(&:amount)
        .sum
    end

    def self.filter(acct_amounts, filter)
      acct_amounts.select { |acct_amount| filter.(acct_amount) }
    end
  end
end
