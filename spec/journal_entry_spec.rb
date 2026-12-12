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
      e1 = described_class.new(date: d1, doc_short_name: 'ck',
        acct_amounts: [AcctAmount.new(d1, 'ck', -50.0), AcctAmount.new(d1, 'rent', 50.0)])
      e2 = described_class.new(date: d2, doc_short_name: 'ck',
        acct_amounts: [AcctAmount.new(d2, 'ck', -200.0), AcctAmount.new(d2, 'supplies', 200.0)])
      entries = [e1, e2]

      expect(described_class.entries_acct_amounts(entries).size).to eq(4)
      expect(described_class.entries_containing_account_code(entries, 'rent')).to eq([e1])
      expect(described_class.total_for_code(entries, 'ck')).to eq(-250.0)
      expect(e1.total_absolute_value).to eq(50.0)
      expect(e1.contains_account?('rent')).to be true
      expect(e1.contains_account?('supplies')).to be false

      expect(described_class.sorted_by_amount_descending(entries)).to eq([e2, e1])
      expect(described_class.sorted_by_date(entries)).to eq([e2, e1])
      expect(entries).to eq([e1, e2]) # not modified
    end

    it 'takes keyword arguments, requiring only date' do
      date = Date.iso8601('2018-05-01')
      entry = described_class.new(date: date)

      expect(entry.to_a).to eq([date, [], nil, '', []])
      expect { described_class.new(date) }.to raise_error(ArgumentError)
      expect { described_class[date] }.to raise_error(ArgumentError)
      expect(described_class[date: date]).to eq(entry)
      expect { described_class.new(doc_short_name: 'ck') }
        .to raise_error(ArgumentError, /missing keyword: :date/)
    end

    it 'stores receipts: and description: without the arguments before them' do
      date = Date.iso8601('2018-05-01')
      entry = described_class.new(date: date, receipts: ['r.pdf'], description: "Lunch\n")

      expect(entry.receipts).to eq(['r.pdf'])
      expect(entry.description).to eq("Lunch\n")
      expect(entry.acct_amounts).to eq([])
      expect(entry.doc_short_name).to be_nil
    end
  end
end
