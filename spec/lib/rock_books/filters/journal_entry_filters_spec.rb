# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/filters/journal_entry_filters'
require_relative '../../../../lib/rock_books/documents/journal_entry'
require_relative '../../../../lib/rock_books/types/acct_amount'
require_relative '../../../../lib/rock_books/types/entry_line'
require_relative '../../../../lib/rock_books/types/expanded_entry'

RSpec.describe RockBooks::JournalEntryFilters do
  def build_expanded_entry(date_str, doc_short_name, account_code, amount_str)
    date = Date.iso8601(date_str)
    entry = RockBooks::JournalEntry.new(
      date:  date,
      total: amount_str,
      lines: [RockBooks::EntryLine.new(account_code: account_code, amount: amount_str)]
    )
    RockBooks::ExpandedEntry.new(
      entry:          entry,
      doc_short_name: doc_short_name,
      acct_amounts:   [
        RockBooks::AcctAmount.new(date, doc_short_name, -BigDecimal(amount_str)),
        RockBooks::AcctAmount.new(date, account_code, BigDecimal(amount_str)),
      ]
    )
  end

  let(:e1) { build_expanded_entry('2020-01-15', 'ck', 'supplies', '50.00') }
  let(:e2) { build_expanded_entry('2020-06-20', 'ck', 'rent', '100.00') }
  let(:e3) { build_expanded_entry('2021-01-15', 'visa', 'supplies', '25.00') }

  let(:entries) { [e1, e2, e3] }

  it 'filters by null_filter, year, month, day, and account_code' do
    expect(described_class.filter(entries, described_class.null_filter)).to eq(entries)
    expect(described_class.filter(entries, described_class.year(2020))).to eq([e1, e2])
    expect(described_class.filter(entries, described_class.month(2020, 6))).to eq([e2])
    expect(described_class.filter(entries, described_class.day(2021, 1, 15))).to eq([e3])
    expect(described_class.filter(entries, described_class.account_code('supplies'))).to eq([e1, e3])
    expect(described_class.account_code('supplies').call(e1)).to be(true)
    expect(described_class.account_code('supplies').call(e2)).to be(false)
  end

  it 'filters by date ranges using both String and Date inputs' do
    expect(described_class.filter(entries, described_class.date_on_or_after('2020-06-01'))).to eq([e2, e3])
    expect(described_class.filter(entries,
      described_class.date_on_or_before(Date.iso8601('2020-06-20')))).to eq([e1, e2])
    expect(described_class.filter(entries,
      described_class.date_in_range('2020-01-01', '2020-12-31'))).to eq([e1, e2])
  end

  it 'combines filters with all, any, and none' do
    filter2020 = described_class.year(2020)
    f_supplies = described_class.account_code('supplies')

    expect(described_class.filter(entries, described_class.all(filter2020, f_supplies))).to eq([e1])
    expect(described_class.filter(entries, described_class.any(filter2020, f_supplies))).to eq([e1, e2, e3])
    expect(described_class.filter(entries, described_class.none(filter2020))).to eq([e3])
  end
end
