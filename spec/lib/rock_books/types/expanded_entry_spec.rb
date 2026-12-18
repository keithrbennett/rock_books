# frozen_string_literal: true

require 'date'
require_relative '../../../../lib/rock_books/documents/journal_entry'
require_relative '../../../../lib/rock_books/types/acct_amount'
require_relative '../../../../lib/rock_books/types/entry_line'
require_relative '../../../../lib/rock_books/types/expanded_entry'

module RockBooks
  RSpec.describe RockBooks::ExpandedEntry do
    let(:d1) { Date.iso8601('2018-05-10') }
    let(:d2) { Date.iso8601('2018-05-05') }

    let(:input1) do
      JournalEntry.new(
        date:        d1,
        total:       '50.00',
        lines:       [EntryLine.new(account_code: 'rent', amount: '50.00')],
        description: 'May rent',
        receipts:    ['05/rent.pdf']
      )
    end

    let(:input2) do
      JournalEntry.new(
        date:  d2,
        total: '200.00',
        lines: [EntryLine.new(account_code: 'supplies', amount: '200.00')]
      )
    end

    let(:e1) do
      described_class.new(
        entry:          input1,
        doc_short_name: 'ck',
        acct_amounts:   [AcctAmount.new(d1, 'ck', '-50.00'), AcctAmount.new(d1, 'rent', '50.00')]
      )
    end

    let(:e2) do
      described_class.new(
        entry:          input2,
        doc_short_name: 'ck',
        acct_amounts:   [AcctAmount.new(d2, 'ck', '-200.00'), AcctAmount.new(d2, 'supplies', '200.00')]
      )
    end

    it 'is immutable, delegates input fields, and computes totals and balance' do
      expect(e1).to be_frozen
      expect(e1.acct_amounts).to be_frozen
      expect(e1.date).to eq(d1)
      expect(e1.total).to eql(BigDecimal('50.00'))
      expect(e1.lines).to eq(input1.lines)
      expect(e1.description).to eq('May rent')
      expect(e1.receipts).to eq(['05/rent.pdf'])
      expect(e1.description_with_receipts).to eq("May rent\nReceipt: 05/rent.pdf\n")
      expect(e1.total_amount).to eql(ZERO)
      expect(e1).to be_balanced
      expect(e1.total_absolute_value).to eql(BigDecimal('50.00'))
      expect(e1.contains_account?('rent')).to be true
      expect(e1.contains_account?('supplies')).to be false
      expect(e1.total_for_code('ck')).to eql(BigDecimal('-50.00'))
    end

    it 'detects unbalanced expanded entries' do
      unbalanced = described_class.new(
        entry:          input1,
        doc_short_name: 'ck',
        acct_amounts:   [AcctAmount.new(d1, 'ck', '-50.00'), AcctAmount.new(d1, 'rent', '51.00')]
      )
      expect(unbalanced.total_amount).to eql(BigDecimal('1.00'))
      expect(unbalanced).not_to be_balanced
    end

    it 'supports collection queries and non-mutating sorting by date and amount' do
      entries = [e1, e2]
      expect(described_class.entries_acct_amounts(entries).size).to eq(4)
      expect(described_class.entries_containing_account_code(entries, 'rent')).to eq([e1])
      expect(described_class.total_for_code(entries, 'ck')).to eql(BigDecimal('-250.00'))
      expect(described_class.sorted_by_amount_descending(entries)).to eq([e2, e1])
      expect(described_class.sorted_by_date(entries)).to eq([e2, e1])
      expect(entries).to eq([e1, e2])
    end

    it 'validates its constructor arguments' do
      expect { described_class.new(entry: 'bad', acct_amounts: []) }
        .to raise_error(Error, /must be a JournalEntry/)
      expect { described_class.new(entry: input1, doc_short_name: 123, acct_amounts: []) }
        .to raise_error(Error, /doc_short_name/)
      expect { described_class.new(entry: input1, acct_amounts: ['bad']) }
        .to raise_error(Error, /Array of AcctAmount/)
    end
  end
end
