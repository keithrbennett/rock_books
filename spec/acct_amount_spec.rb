# frozen_string_literal: true

require 'date'
require_relative '../lib/rock_books/types/acct_amount'
require_relative '../lib/rock_books/filters/acct_amount_filters'

module RockBooks
  RSpec.describe RockBooks::AcctAmount do
    it 'is immutable, accepts positional or keyword arguments, and coerces amounts to BigDecimal' do
      date = Date.iso8601('2018-05-16')
      code = +'101'
      obj = described_class.new(date, code, '12.34')
      code << '.mutated'

      expect(obj).to be_frozen
      expect(obj.date).to eq(date)
      expect(obj.code).to eq('101')
      expect(obj.code).to be_frozen
      expect(obj.amount).to eql(BigDecimal('12.34'))
      expect(obj).not_to respond_to(:amount=)
      expect(obj).not_to respond_to(:[]=)

      kw_obj = described_class.new(code: '101', amount: 1)
      expect(kw_obj.date).to be_nil
      expect(kw_obj.code).to eq('101')
      expect(kw_obj.amount).to eql(BigDecimal('1'))
      expect(described_class.new(code: '101').amount).to be_nil
      expect { described_class.new(amount: Float::NAN) }.to raise_error(ArgumentError, /finite/)
      expect { described_class.new(amount: Object.new) }.to raise_error(ArgumentError, /Cannot convert/)
    end

    it 'aggregates, filters, and totals amounts by account code with exact BigDecimal precision' do
      date = Date.iso8601('2018-05-16')
      amounts = [
        described_class.new(date, 'ck', '-0.10'),
        described_class.new(date, 'supplies', '0.10'),
        described_class.new(date, 'ck', '-0.20'),
        described_class.new(date, 'supplies', '0.20'),
      ]

      totals = described_class.aggregate_amounts_by_account(amounts)
      expect(totals).to eq('ck' => BigDecimal('-0.30'), 'supplies' => BigDecimal('0.30'))
      expect(totals['supplies']).to be_a(BigDecimal)
      expect(described_class.containing_code(amounts, 'supplies').size).to eq(2)
      expect(described_class.total_amount_for_code(amounts, 'supplies')).to eq(BigDecimal('0.30'))
      expect(described_class.total_amount([])).to eq(BigDecimal('0'))
      expect(described_class.total_amount([])).to be_a(BigDecimal)
      filtered = described_class.filter(amounts, AcctAmountFilters.account_code('ck'))
      expect(filtered.map(&:code)).to eq(%w[ck ck])
    end

    it 'serializes to JSON with the amount as an exact decimal string' do
      obj = described_class.new(Date.iso8601('2018-05-16'), 'ck', '-0.10')
      expect(JSON.parse(obj.to_json)).to eq('date' => '2018-05-16', 'code' => 'ck', 'amount' => '-0.10')
      expect(JSON.parse(described_class.new.to_json)).to eq('date' => nil, 'code' => nil, 'amount' => nil)
    end
  end
end
