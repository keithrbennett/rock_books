# frozen_string_literal: true

module RockBooks
  JournalEntryContext = Struct.new(:journal, :linenum, :line) do
    def chart_of_accounts
      journal.chart_of_accounts
    end

    def journal_label
      (journal.short_name.nil? || journal.short_name.empty?) ? '(untitled)' : journal.short_name
    end

    def file_fragment
      journal&.filespec ? " in '#{journal.filespec}'" : ''
    end

    def to_s
      "Journal '#{journal_label}'#{file_fragment}, line ##{linenum}, text: #{line}"
    end
  end
end
