# frozen_string_literal: true

require 'rspec'

require_relative 'samples'
require_relative '../lib/rock_books/documents/journal'
require_relative '../lib/rock_books/documents/journal_entry'

module RockBooks
  RSpec.describe RockBooks::JournalEntry do
    let(:general_journal) do
      gj_filespec = File.join(File.dirname(__FILE__), 'samples', 'general_journal.txt')
      Journal.from_file(Samples.chart_of_accounts, gj_filespec)
    end

    it 'provides the correct values for total_amount and balanced? when zero' do
      journal_entry = general_journal.entries.first
      acct_amounts = journal_entry.acct_amounts
      expect(acct_amounts.map(&:amount)).to eq([1000.00, 2500.00, -500.00, -800.00, -2200.00])
      expect(journal_entry.total_amount).to eq(0)
      expect(journal_entry.balanced?).to be(true)
    end


    it 'provides the correct values for total_amount and balanced? when NOT zero' do
      journal_entry = general_journal.entries.first
      acct_amounts = journal_entry.acct_amounts
      acct_amounts.first.amount = 1001.00  # from 1000.00
      expect(acct_amounts.map(&:amount)).to eq([1001.00, 2500.00, -500.00, -800.00, -2200.00])
      expect(journal_entry.total_amount).to eq(1.00)
      expect(journal_entry.balanced?).to be(false)
    end

    it 'supports entry queries, totals, and sorting by amount and date' do
      d1 = Date.iso8601('2018-05-10')
      d2 = Date.iso8601('2018-05-05')
      e1 = described_class.new(d1, [AcctAmount.new(d1, 'ck', -50.0), AcctAmount.new(d1, 'rent', 50.0)], 'ck')
      e2 = described_class.new(d2, [AcctAmount.new(d2, 'ck', -200.0), AcctAmount.new(d2, 'supplies', 200.0)],
        'ck')
      entries = [e1, e2]

      expect(described_class.entries_acct_amounts(entries).size).to eq(4)
      expect(described_class.entries_containing_account_code(entries, 'rent')).to eq([e1])
      expect(described_class.total_for_code(entries, 'ck')).to eq(-250.0)
      expect(e1.total_absolute_value).to eq(50.0)
      expect(e1.contains_account?('rent')).to be true
      expect(e1.contains_account?('supplies')).to be false

      described_class.sort_entries_by_amount_descending!(entries)
      expect(entries).to eq([e2, e1])

      described_class.sort_entries_by_date!(entries)
      expect(entries).to eq([e2, e1])
    end
  end
end
