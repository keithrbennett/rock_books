# frozen_string_literal: true

require_relative '../errors/error'

module RockBooks
  AccountType = Data.define(:symbol, :singular_name, :plural_name)
  class AccountType
    ASSET     = new(symbol: :asset,     singular_name: 'Asset',     plural_name: 'Assets')
    LIABILITY = new(symbol: :liability, singular_name: 'Liability', plural_name: 'Liabilities')
    EQUITY    = new(symbol: :equity,    singular_name: 'Equity',    plural_name: 'Equity')
    INCOME    = new(symbol: :income,    singular_name: 'Income',    plural_name: 'Income')
    EXPENSE   = new(symbol: :expense,   singular_name: 'Expense',   plural_name: 'Expenses')

    ALL_TYPES = [ASSET, LIABILITY, EQUITY, INCOME, EXPENSE].freeze

    WORD_TO_TYPE = {
      'asset'     => ASSET,
      'liability' => LIABILITY,
      'equity'    => EQUITY,
      'income'    => INCOME,
      'expense'   => EXPENSE,
    }.freeze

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

    # Parses an account type token from a text chart of accounts.
    # Checks exact account type words first (any capitalization), so 'equity' is not
    # misread as expense, then falls back to the legacy single-letter rule.
    def self.parse(token)
      unless token.is_a?(String) && !token.empty?
        raise Error, "Account type of #{token.inspect} not valid. " \
          "Must be one of #{WORD_TO_TYPE.keys.join(', ')}."
      end

      exact = WORD_TO_TYPE[token.downcase]
      return exact if exact

      # Legacy first-letter fallback (A, L, O, I, E): this exists so old chart of accounts
      # data keeps loading and must not be removed even if no current file seems to need it.
      LETTER_TO_TYPE.fetch(token[0].upcase) do
        raise Error, "Account type of #{token} not valid. " \
          "Must be one of #{WORD_TO_TYPE.keys.join(', ')} " \
          "(or legacy letters #{LETTER_TO_TYPE.keys.join(', ')})."
      end
    end

    # Strict parser for JSON/YAML inputs: accepts only the exact lowercase canonical words.
    def self.from_word(word)
      unless word.is_a?(String) && WORD_TO_TYPE.key?(word)
        raise Error, "Account type #{word.inspect} is not valid. " \
          "Must be one of: #{WORD_TO_TYPE.keys.join(', ')}."
      end

      WORD_TO_TYPE.fetch(word)
    end

    # Backward-compatible alias for AccountType.parse.
    def self.letter_to_type(string)
      parse(string)
    end

    def self.symbol_to_type(symbol)
      SYMBOL_TO_TYPE[symbol]
    end
  end
end
