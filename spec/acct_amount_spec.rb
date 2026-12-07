require_relative '../lib/rock_books/documents/journal'

module RockBooks

  RSpec.describe RockBooks::AcctAmount do

    it 'can output and parse YAML correctly' do
      code = '333'; amount = 1000; date = Date.iso8601('2018-05-16')
      obj = AcctAmount.new(date, code, amount)

      parsed_obj = YAML.load(obj.to_yaml, permitted_classes: [RockBooks::AcctAmount, Date, Symbol])

      expect(parsed_obj.date).to eq(date)
      expect(parsed_obj.code).to eq(code)
      expect(parsed_obj.amount).to eq(amount)
    end

    it 'aggregates, filters, and totals amounts by account code with rounding' do
      date = Date.iso8601('2018-05-16')
      amounts = [
        AcctAmount.new(date, 'ck', -10.10),
        AcctAmount.new(date, 'supplies', 10.10),
        AcctAmount.new(date, 'ck', -20.20),
        AcctAmount.new(date, 'supplies', 20.20)
      ]

      expect(AcctAmount.aggregate_amounts_by_account(amounts)).to eq('ck' => -30.3, 'supplies' => 30.3)
      expect(AcctAmount.containing_code(amounts, 'supplies').size).to eq(2)
      expect(AcctAmount.total_amount_for_code(amounts, 'supplies').round(2)).to eq(30.3)
      filtered = AcctAmount.filter(amounts, AcctAmountFilters.account_code('ck'))
      expect(filtered.map(&:code)).to eq(%w[ck ck])
    end

  end
end
