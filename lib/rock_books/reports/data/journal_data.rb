# frozen_string_literal: true

require_relative '../../constants'
require_relative '../../types/acct_amount'
require_relative '../../types/expanded_entry'

module RockBooks
  class JournalData
    attr_reader :journal, :context

    def initialize(journal:, context:)
      @journal = journal
      @context = context
    end

    def entries
      journal.expanded_entries
    end

    def fetch
      totals = AcctAmount.aggregate_amounts_by_account(ExpandedEntry.entries_acct_amounts(entries))
      {
        code:              journal.account_code,
        name:              context.chart_of_accounts.name_for_code(journal.account_code),
        title:             journal.title,
        short_name:        journal.short_name,
        doc_type:          journal.doc_type,
        debit_or_credit:   journal.debit_or_credit,
        start_date:        context.chart_of_accounts.start_date,
        end_date:          context.chart_of_accounts.end_date,
        entries:           entries,
        totals:            totals,
        grand_total:       totals.values.sum(ZERO),
        max_acct_code_len: context.chart_of_accounts.max_account_code_length,
      }
    end
  end
end
