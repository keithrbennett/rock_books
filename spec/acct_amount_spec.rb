# frozen_string_literal: true

require_relative '../lib/rock_books/documents/journal'

module RockBooks
  RSpec.describe RockBooks::AcctAmount do
    it 'can output and parse YAML correctly' do
      code = '333'
      amount = 1000
      date = Date.iso8601('2018-05-16')
      obj = described_class.new(date, code, amount)

      parsed_obj = YAML.load(obj.to_yaml, permitted_classes: [described_class, Date, Symbol])

      expect(parsed_obj.date).to eq(date)
      expect(parsed_obj.code).to eq(code)
      expect(parsed_obj.amount).to eq(amount)
    end

    it 'aggregates, filters, and totals amounts by account code with rounding' do
      date = Date.iso8601('2018-05-16')
      amounts = [
        described_class.new(date, 'ck', -10.10),
        described_class.new(date, 'supplies', 10.10),
        described_class.new(date, 'ck', -20.20),
        described_class.new(date, 'supplies', 20.20),
      ]

      expect(described_class.aggregate_amounts_by_account(amounts)).to eq('ck' => -30.3, 'supplies' => 30.3)
      expect(described_class.containing_code(amounts, 'supplies').size).to eq(2)
      expect(described_class.total_amount_for_code(amounts, 'supplies').round(2)).to eq(30.3)
      filtered = described_class.filter(amounts, AcctAmountFilters.account_code('ck'))
      expect(filtered.map(&:code)).to eq(%w[ck ck])
    end
  end
end
