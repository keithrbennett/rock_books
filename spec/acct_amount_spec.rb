# frozen_string_literal: true

require_relative '../lib/rock_books/documents/journal'

module RockBooks
  RSpec.describe RockBooks::AcctAmount do
    it 'can output and parse YAML correctly' do
      code = '333'
      amount = 1000
      date = Date.iso8601('2018-05-16')
      obj = described_class.new(date, code, amount)

      parsed_obj = YAML.load(obj.to_yaml, permitted_classes: [described_class, BigDecimal, Date, Symbol])

      expect(parsed_obj.date).to eq(date)
      expect(parsed_obj.code).to eq(code)
      expect(parsed_obj.amount).to eq(BigDecimal('1000'))
      expect(parsed_obj.amount).to be_a(BigDecimal)
    end

    it 'converts Float amounts in YAML dumps from before the BigDecimal migration' do
      legacy_yaml = <<~YAML
        --- !ruby/struct:RockBooks::AcctAmount
        date: 2018-05-16
        code: '333'
        amount: -12.34
      YAML

      parsed_obj = YAML.load(legacy_yaml, permitted_classes: [described_class, Date, Symbol])

      expect(parsed_obj.amount).to eql(BigDecimal('-12.34'))
      expect(parsed_obj.date).to eq(Date.iso8601('2018-05-16'))
      expect(parsed_obj.code).to eq('333')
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

    it 'accepts keyword arguments like a plain Struct and coerces the amount' do
      obj = described_class.new(code: '101', amount: 1)
      expect(obj.date).to be_nil
      expect(obj.code).to eq('101')
      expect(obj.amount).to eq(BigDecimal('1'))
      expect(obj.amount).to be_a(BigDecimal)
      expect(described_class.new(code: '101').amount).to be_nil
      expect { described_class.new(amount: Float::NAN) }.to raise_error(ArgumentError, /finite/)
    end

    it 'serializes to JSON with the amount as an exact decimal string' do
      obj = described_class.new(Date.iso8601('2018-05-16'), 'ck', '-0.10')
      expect(JSON.parse(obj.to_json)).to eq('date' => '2018-05-16', 'code' => 'ck', 'amount' => '-0.10')
      expect(JSON.parse(described_class.new.to_json)).to eq('date' => nil, 'code' => nil, 'amount' => nil)
    end

    it 'coerces amounts assigned via amount= to BigDecimal and validates them' do
      obj = described_class.new(nil, 'ck', 1)

      obj.amount = 0.1
      expect(obj.amount).to eq(BigDecimal('0.1'))
      expect(obj.amount).to be_a(BigDecimal)

      obj.amount = '12.34'
      expect(obj.amount).to eq(BigDecimal('12.34'))

      obj.amount = nil
      expect(obj.amount).to be_nil

      expect { obj.amount = Float::NAN }.to raise_error(ArgumentError, /finite/)
      expect { obj.amount = Object.new }.to raise_error(ArgumentError, /Cannot convert/)
    end

    it 'coerces amounts assigned via []= by any amount key and leaves other members alone' do
      obj = described_class.new(nil, 'ck', 1)

      [:amount, 'amount', 2, -1, 2.0, -1.0, Rational(2)].each do |key|
        obj[key] = 5
        expect(obj.amount).to eq(BigDecimal('5'))
        expect(obj.amount).to be_a(BigDecimal)
        expect { obj[key] = Float::INFINITY }.to raise_error(ArgumentError, /finite/)
        expect { obj[key] = true }.to raise_error(ArgumentError, /Cannot convert/)
      end

      obj[:amount] = nil
      expect(obj.amount).to be_nil

      obj[:code] = 'supplies'
      obj[1] = 'rent'
      obj[-2] = 'utilities'
      expect(obj.code).to eq('utilities')
      expect { obj[3] = 1 }.to raise_error(IndexError)
      expect { obj[Object.new] = 1 }.to raise_error(TypeError)
    end
  end
end
