# frozen_string_literal: true

require_relative '../../../../lib/rock_books/types/entry_line'

module RockBooks
  RSpec.describe RockBooks::EntryLine do
    it 'is immutable and coerces whole-cent BigDecimal, Integer, and String amounts' do
      code = +'supplies'
      line = described_class.new(account_code: code, amount: '257.25')
      code << '.mutated'

      expect(line).to be_frozen
      expect(line.account_code).to eq('supplies')
      expect(line.account_code).to be_frozen
      expect(line.amount).to eql(BigDecimal('257.25'))
      expect(line.to_h).to eq('account_code' => 'supplies', 'amount' => '257.25')
      expect(line.to_h.keys).to eq(%w[account_code amount])

      expect(described_class.new('insurance', 750).amount).to eql(BigDecimal('750'))
      expect(described_class.new('insurance', 750).to_h['amount']).to eq('750.00')
      expect(described_class.new('own.equity', BigDecimal('-5000.00')).to_h['amount']).to eq('-5000.00')
      expect(described_class.new('supplies', '-0.00').amount).to eql(ZERO)
      expect(described_class.new('supplies', '-0.00').to_h['amount']).to eq('0.00')
      expect(described_class.new('supplies', '1.250').amount).to eql(BigDecimal('1.25'))
    end

    it 'rejects floats, sub-cent precision, non-finite values, and invalid strings' do
      expect { described_class.new('supplies', 12.34) }
        .to raise_error(Error, /cannot be a Float/)
      expect { described_class.new('supplies', '1.005') }
        .to raise_error(Error, /more than 2 decimal places/)
      expect { described_class.new('supplies', BigDecimal('1.005')) }
        .to raise_error(Error, /more than 2 decimal places/)
      expect { described_class.new('supplies', BigDecimal('Infinity')) }
        .to raise_error(Error, /must be finite/)
      expect { described_class.new('supplies', BigDecimal('NaN')) }
        .to raise_error(Error, /must be finite/)

      %w[1e2 1_000 1,000 .5 1. abc].each do |bad|
        expect { described_class.new('supplies', bad) }
          .to raise_error(Error, /Invalid amount string/), bad
      end

      expect { described_class.new('supplies', nil) }
        .to raise_error(Error, /Invalid amount/)
    end

    it 'rejects invalid account codes' do
      ['', '   ', 'bad code', "bad\ncode", nil, 101].each do |bad|
        expect { described_class.new(bad, '10.00') }
          .to raise_error(Error, /account_code/), bad.inspect
      end
    end
  end
end
