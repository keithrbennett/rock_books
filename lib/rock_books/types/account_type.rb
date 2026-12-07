# frozen_string_literal: true

require_relative '../errors/error'

module RockBooks
  AccountType = Struct.new(:symbol, :singular_name, :plural_name)
  class AccountType
    ASSET         = new(:asset,      'Asset',      'Assets')
    LIABILITY     = new(:liability,  'Liability',  'Liabilities')
    EQUITY        = new(:equity,     'Equity',     'Equity')
    INCOME        = new(:income,     'Income',     'Income')
    EXPENSE       = new(:expense,    'Expense',    'Expenses')

    ALL_TYPES = [ASSET, LIABILITY, EQUITY, INCOME, EXPENSE].freeze

    LETTER_TO_TYPE = {
      'A' => ASSET,
      'L' => LIABILITY,
      'O' => EQUITY,
      'I' => INCOME,
      'E' => EXPENSE,
    }.freeze

    SYMBOL_TO_TYPE = {
      asset:     ASSET,
      liability: LIABILITY,
      equity:    EQUITY,
      income:    INCOME,
      expense:   EXPENSE,
    }.freeze

    # Converts type upper case letter representation to a type object (e.g. 'A' => ASSET)
    def self.letter_to_type(string)
      key = string[0].upcase
      LETTER_TO_TYPE.fetch(key) do
        raise Error, "Account type of #{string} not valid. " \
            "Must be one of #{LETTER_TO_TYPE.keys} (#{ALL_TYPES.map(&:singular_name)})"
      end
    end

    def self.symbol_to_type(symbol)
      SYMBOL_TO_TYPE[symbol]
    end
  end
end
