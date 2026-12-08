# frozen_string_literal: true

require 'amazing_print'

require_relative '../constants'
require_relative 'chart_of_accounts'
require_relative 'journal'
require_relative '../filters/journal_entry_filters'  # for shell mode
require_relative '../helpers/parse_helper'
require_relative '../reports/book_set_reporter'

require 'erb'

module RockBooks
  BookSet = Struct.new(:run_options, :chart_of_accounts, :journals)
  class BookSet
    FILTERS = JournalEntryFilters



    def extra_output_line
      run_options.extra_output_line
    end

    def receipts_enabled?
      RockBooks.receipts_enabled?(run_options)
    end

    def journal_names
      journals.map(&:short_name)
    end
    alias jnames journal_names


    # NOTE: Unfiltered!
    def all_acct_amounts
      @all_acct_amounts ||= Journal.acct_amounts_in_documents(journals)
    end

    def all_entries
      @all_entries ||= Journal.entries_in_documents(journals)
    end

    def all_reports(filter = nil)
      BookSetReporter.new(self, filter).get_all_report_data
    end
  end
end
