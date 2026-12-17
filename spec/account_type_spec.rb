# frozen_string_literal: true

require_relative '../lib/rock_books/types/account_type'

module RockBooks
  RSpec.describe RockBooks::AccountType do
    describe '.parse' do
      it 'matches exact account type words in any capitalization before first-letter fallback' do
        {
          'asset'     => AccountType::ASSET,
          'Asset'     => AccountType::ASSET,
          'ASSET'     => AccountType::ASSET,
          'liability' => AccountType::LIABILITY,
          'Liability' => AccountType::LIABILITY,
          'LIABILITY' => AccountType::LIABILITY,
          'equity'    => AccountType::EQUITY,
          'Equity'    => AccountType::EQUITY,
          'EQUITY'    => AccountType::EQUITY,
          'income'    => AccountType::INCOME,
          'Income'    => AccountType::INCOME,
          'INCOME'    => AccountType::INCOME,
          'expense'   => AccountType::EXPENSE,
          'Expense'   => AccountType::EXPENSE,
          'EXPENSE'   => AccountType::EXPENSE,
        }.each do |token, expected|
          expect(described_class.parse(token)).to eq(expected), token
        end
      end

      it 'falls back to legacy first letters (A, L, O, I, E) for older charts of accounts' do
        {
          'A'      => AccountType::ASSET,
          'a'      => AccountType::ASSET,
          'L'      => AccountType::LIABILITY,
          'O'      => AccountType::EQUITY,
          'o'      => AccountType::EQUITY,
          'Owner'  => AccountType::EQUITY,
          'I'      => AccountType::INCOME,
          'E'      => AccountType::EXPENSE,
          'EXP'    => AccountType::EXPENSE,
          'Assets' => AccountType::ASSET,
        }.each do |token, expected|
          expect(described_class.parse(token)).to eq(expected), token
        end
      end

      it 'raises Error for invalid, empty, or non-string tokens' do
        ['nonexistent type', 'Z', '', nil, :asset].each do |token|
          expect { described_class.parse(token) }.to raise_error(Error, /not valid/), token.inspect
        end
      end
    end

    describe '.from_word' do
      it 'accepts exact lowercase canonical words' do
        expect(described_class.from_word('asset')).to eq(AccountType::ASSET)
        expect(described_class.from_word('liability')).to eq(AccountType::LIABILITY)
        expect(described_class.from_word('equity')).to eq(AccountType::EQUITY)
        expect(described_class.from_word('income')).to eq(AccountType::INCOME)
        expect(described_class.from_word('expense')).to eq(AccountType::EXPENSE)
      end

      it 'rejects uppercase words, legacy letters, symbols, and unknown strings' do
        ['Asset', 'EQUITY', 'A', 'O', 'E', 'EXP', '', nil, :asset].each do |token|
          expect { described_class.from_word(token) }.to raise_error(Error, /not valid/), token.inspect
        end
      end
    end

    it 'keeps letter_to_type and symbol_to_type working and freezes instances' do
      expect(described_class.letter_to_type('A')).to eq(AccountType::ASSET)
      expect(described_class.letter_to_type('Equity')).to eq(AccountType::EQUITY)
      expect(described_class.letter_to_type('EXP')).to eq(AccountType::EXPENSE)
      expect(described_class.symbol_to_type(:equity)).to eq(AccountType::EQUITY)
      expect(AccountType::ASSET).to be_frozen
    end
  end
end
