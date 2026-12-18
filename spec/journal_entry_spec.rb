# frozen_string_literal: true

require 'rspec'

require_relative 'samples'
require_relative '../lib/rock_books/documents/journal'
require_relative '../lib/rock_books/documents/journal_entry'
require_relative '../lib/rock_books/types/entry_line'
require_relative '../lib/rock_books/types/expanded_entry'

module RockBooks
  RSpec.describe RockBooks::JournalEntry do
    let(:date) { Date.iso8601('2018-05-01') }
    let(:line1) { EntryLine.new(account_code: 'supplies', amount: '25.00') }
    let(:line2) { EntryLine.new(account_code: 'ship.exp', amount: '10.00') }

    it 'is immutable and stores regular journal entries with total, lines, description, and receipts' do
      desc = +'Office supplies'
      receipt = +'05/staples.pdf'
      entry = described_class.new(
        date:        date,
        total:       '35.00',
        lines:       [line1, line2],
        description: desc,
        receipts:    [receipt]
      )
      desc << ' mutated'
      receipt << '.mutated'

      expect(entry).to be_frozen
      expect(entry.date).to eq(date)
      expect(entry.total).to eql(BigDecimal('35.00'))
      expect(entry.lines).to eq([line1, line2])
      expect(entry.lines).to be_frozen
      expect(entry.description).to eq('Office supplies')
      expect(entry.description).to be_frozen
      expect(entry.receipts).to eq(['05/staples.pdf'])
      expect(entry.receipts).to be_frozen
      expect(entry.receipts.first).to be_frozen
      expect(entry.line_total).to eql(BigDecimal('35.00'))
      expect(entry).to be_regular
      expect(entry).not_to be_general
      expect(entry).to be_split
      expect(entry.description_lines).to eq(['Office supplies'])
      expect(entry.description_with_receipts).to eq("Office supplies\nReceipt: 05/staples.pdf\n")
    end

    it 'stores general journal entries with nil total and omits absent optional fields in to_h' do
      general = described_class.new(
        date:  date,
        lines: [
          EntryLine.new(account_code: 'tr.airfare', amount: '300.00'),
          EntryLine.new(account_code: 'loan.to.sh', amount: '-300.00'),
        ]
      )
      expect(general).to be_general
      expect(general).not_to be_regular
      expect(general.total).to be_nil
      expect(general.line_total).to eql(ZERO)
      expect(general.description).to eq('')
      expect(general.receipts).to eq([])
      expect(general.description_lines).to eq([])
      expect(general.description_with_receipts).to eq('')
      expect(general.to_h).to eq(
        'date'  => '2018-05-01',
        'lines' => [
          { 'account_code' => 'tr.airfare', 'amount' => '300.00' },
          { 'account_code' => 'loan.to.sh', 'amount' => '-300.00' },
        ]
      )
      expect(general.to_h.keys).to eq(%w[date lines])
    end

    it 'serializes regular entries to a canonical hash in key order' do
      entry = described_class.new(
        date:        date,
        total:       '25.00',
        lines:       [line1],
        description: 'Supplies',
        receipts:    ['05/r.pdf']
      )
      expect(entry.to_h).to eq(
        'date'        => '2018-05-01',
        'total'       => '25.00',
        'lines'       => [{ 'account_code' => 'supplies', 'amount' => '25.00' }],
        'description' => 'Supplies',
        'receipts'    => ['05/r.pdf']
      )
      expect(entry.to_h.keys).to eq(%w[date total lines description receipts])
      expect(entry).not_to be_split
    end

    it 'validates date, total, lines, balance, description, and receipts' do
      expect { described_class.new(date: '2018-05-01', total: '25.00', lines: [line1]) }
        .to raise_error(Error, /date must be a Date/)
      expect { described_class.new(date: date, total: '25.00', lines: []) }
        .to raise_error(Error, /at least one EntryLine/)
      expect { described_class.new(date: date, total: '25.00', lines: ['not a line']) }
        .to raise_error(Error, /at least one EntryLine/)
      expect { described_class.new(date: date, total: 1.5, lines: [line1]) }
        .to raise_error(Error, /cannot be a Float/)
      expect { described_class.new(date: date, total: '1.005', lines: [line1]) }
        .to raise_error(Error, /more than 2 decimal places/)
      expect { described_class.new(date: date, total: '30.00', lines: [line1]) }
        .to raise_error(Error, /does not equal total/)
      expect { described_class.new(date: date, lines: [line1]) }
        .to raise_error(Error, /must sum to 0\.00/)
      expect { described_class.new(date: date, total: '25.00', lines: [line1], description: nil) }
        .to raise_error(Error, /description must be a String/)
      expect { described_class.new(date: date, total: '25.00', lines: [line1], receipts: ['']) }
        .to raise_error(Error, /receipts must be an Array of non-empty Strings/)
    end
  end
end
