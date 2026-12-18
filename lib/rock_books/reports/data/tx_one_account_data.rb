# frozen_string_literal: true

require_relative '../../constants'
require_relative '../../types/expanded_entry'
require_relative '../helpers/text_report_helper'

module RockBooks
  class TxOneAccountData
    include TextReportHelper

    attr_reader :context, :account_code, :account, :entries, :account_total, :totals


    def initialize(context:, account_code:)
      @context = context
      @account_code = account_code
    end

    def fetch
      account = context.chart_of_accounts.account_for_code(account_code)
      account_string = "#{account.code} -- #{account.name}  (#{account.type.to_s.capitalize})"
      # select keeps the date order of all_entries, so no sort is needed.
      entries = ExpandedEntry.entries_containing_account_code(context.all_entries, account_code)
      account_total = ExpandedEntry.total_for_code(entries, account_code)
      totals = AcctAmount.aggregate_amounts_by_account(ExpandedEntry.entries_acct_amounts(entries))


      {
        account_string: account_string,
        entries:        entries,
        total:          account_total,
        totals:         totals,
        grand_total:    totals.values.sum(ZERO),
      }
    end
  end
end
