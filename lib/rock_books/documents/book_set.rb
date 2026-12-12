# frozen_string_literal: true

require 'amazing_print'

require_relative '../constants'
require_relative 'chart_of_accounts'
require_relative 'journal'
require_relative 'journal_entry'
require_relative '../helpers/parse_helper'
require_relative '../reports/book_set_reporter'

require 'erb'

module RockBooks
  BookSet = Struct.new(:run_options, :chart_of_accounts, :journals)
  class BookSet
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


    def all_acct_amounts
      @all_acct_amounts ||= JournalEntry.entries_acct_amounts(all_entries)
    end

    # All entries, sorted by date and document short name. The reports share this
    # array, so it is sorted only once; it is frozen so that no caller can reorder it.
    def all_entries
      @all_entries ||= Journal.entries_in_documents(journals).freeze
    end

    # All entries, sorted by descending amount; frozen and shared, like all_entries.
    def all_entries_by_amount
      @all_entries_by_amount ||= JournalEntry.sorted_by_amount_descending(all_entries).freeze
    end

    def all_reports
      BookSetReporter.new(self).get_all_report_data
    end
  end
end
