# frozen_string_literal: true

require_relative '../../constants'
require_relative '../../documents/journal_entry'

module RockBooks
  class MultidocTxnReportData
    attr_reader :context, :entries, :totals

    def initialize(context:, sort_by:)
      @context = context
      @entries = fetch_entries(sort_by)
      @totals = fetch_totals
    end

    def fetch
      {
        journals:    context.journals,
        entries:     entries,
        totals:      totals,
        grand_total: totals.values.sum(ZERO),
      }
    end

    private def fetch_entries(sort_by)
      sort_by == :amount ? context.all_entries_by_amount : context.all_entries
    end

    # From the date-ordered entries for both sort orders, so that the totals hash
    # has the same key order in the by-date and by-amount report data.
    private def fetch_totals
      AcctAmount.aggregate_amounts_by_account(JournalEntry.entries_acct_amounts(context.all_entries))
    end
  end
end
