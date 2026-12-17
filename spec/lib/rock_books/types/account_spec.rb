# frozen_string_literal: true

require_relative '../../../../lib/rock_books/types/account'

module RockBooks
  RSpec.describe RockBooks::Account do
    it 'is immutable and supports positional and keyword construction' do
      code = +'ck.hsbc'
      name = +'HSBC Checking'
      positional = described_class.new(code, :asset, name)
      keyword = described_class.new(code: 'ck.hsbc', type: :asset, name: 'HSBC Checking')

      code << '.mutated'
      name << ' Mutated'

      expect(positional).to eq(keyword)
      expect(positional).to be_frozen
      expect(positional.code).to eq('ck.hsbc')
      expect(positional.code).to be_frozen
      expect(positional.name).to eq('HSBC Checking')
      expect(positional.name).to be_frozen
      expect(positional).not_to respond_to(:code=)
    end

    it 'serializes to a canonical string-keyed hash' do
      account = described_class.new(code: 'own.equity', type: :equity, name: "Owner's Equity")
      expect(account.to_h).to eq(
        'code' => 'own.equity',
        'type' => 'equity',
        'name' => "Owner's Equity"
      )
      expect(account.to_h.keys).to eq(%w[code type name])
    end

    it 'validates code, type, and name' do
      expect { described_class.new('bad code', :asset, 'Cash') }
        .to raise_error(Error, /may only contain/)
      expect { described_class.new('', :asset, 'Cash') }
        .to raise_error(Error, /may only contain/)
      expect { described_class.new(101, :asset, 'Cash') }
        .to raise_error(Error, /may only contain/)

      expect { described_class.new('ck', :bogus, 'Cash') }
        .to raise_error(Error, /Account type :bogus is not valid/)
      expect { described_class.new('ck', 'asset', 'Cash') }
        .to raise_error(Error, /Account type "asset" is not valid/)

      expect { described_class.new('ck', :asset, '') }
        .to raise_error(Error, /non-empty single-line/)
      expect { described_class.new('ck', :asset, '   ') }
        .to raise_error(Error, /non-empty single-line/)
      expect { described_class.new('ck', :asset, "Line 1\nLine 2") }
        .to raise_error(Error, /non-empty single-line/)
      expect { described_class.new('ck', :asset, nil) }
        .to raise_error(Error, /non-empty single-line/)
    end
  end
end
