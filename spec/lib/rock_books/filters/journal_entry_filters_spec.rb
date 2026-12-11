# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/filters/journal_entry_filters'
require_relative '../../../../lib/rock_books/documents/journal_entry'
require_relative '../../../../lib/rock_books/types/acct_amount'

RSpec.describe RockBooks::JournalEntryFilters do
  let(:e1) do
    RockBooks::JournalEntry.new(
      date:           Date.iso8601('2020-01-15'),
      acct_amounts:   [RockBooks::AcctAmount.new(Date.iso8601('2020-01-15'), 'ck', -50.0),
        RockBooks::AcctAmount.new(Date.iso8601('2020-01-15'), 'supplies', 50.0)],
      doc_short_name: 'ck'
    )
  end

  let(:e2) do
    RockBooks::JournalEntry.new(
      date:           Date.iso8601('2020-06-20'),
      acct_amounts:   [RockBooks::AcctAmount.new(Date.iso8601('2020-06-20'), 'ck', -100.0),
        RockBooks::AcctAmount.new(Date.iso8601('2020-06-20'), 'rent', 100.0)],
      doc_short_name: 'ck'
    )
  end

  let(:e3) do
    RockBooks::JournalEntry.new(
      date:           Date.iso8601('2021-01-15'),
      acct_amounts:   [RockBooks::AcctAmount.new(Date.iso8601('2021-01-15'), 'visa', -25.0),
        RockBooks::AcctAmount.new(Date.iso8601('2021-01-15'), 'supplies', 25.0)],
      doc_short_name: 'visa'
    )
  end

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
