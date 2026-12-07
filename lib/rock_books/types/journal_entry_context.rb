# frozen_string_literal: true

module RockBooks
  JournalEntryContext = Struct.new(:journal, :linenum, :line) do
    def chart_of_accounts
      journal.chart_of_accounts
    end

    def to_s
      "Journal '#{journal.short_name}', line ##{linenum}, text: #{line}"
    end
  end
end
