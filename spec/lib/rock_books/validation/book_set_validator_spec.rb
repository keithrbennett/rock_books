# frozen_string_literal: true

require 'date'
require 'stringio'
require_relative '../../../spec_helper'
require_relative '../../../../lib/rock_books/documents/book_set'
require_relative '../../../../lib/rock_books/documents/chart_of_accounts'
require_relative '../../../../lib/rock_books/documents/journal'
require_relative '../../../../lib/rock_books/documents/journal_entry'
require_relative '../../../../lib/rock_books/types/account'
require_relative '../../../../lib/rock_books/types/entry_line'
require_relative '../../../../lib/rock_books/validation/book_set_validator'

module RockBooks
  RSpec.describe Validation::BookSetValidator do
    let(:chart) do
      ChartOfAccounts.new(
        title:      '2020 Chart',
        entity:     'Test Corp',
        start_date: Date.iso8601('2020-01-01'),
        end_date:   Date.iso8601('2020-12-31'),
        items:      [
          Account.new('ck', :asset, 'Checking'),
          Account.new('supplies', :expense, 'Supplies'),
        ]
      )
    end

    def build_journal(short_name: 'ck', account_code: 'ck', text_file_name: nil, items: [])
      Journal.new(
        doc_type:        'journal',
        text_file_name:  text_file_name,
        title:           "Journal #{short_name}",
        short_name:      short_name,
        account_code:    account_code,
        debit_or_credit: :debit,
        items:           items
      )
    end

    it 'accepts a valid BookSet and warns on own-account references' do
      own_entry = JournalEntry.new(
        date:  Date.iso8601('2020-05-01'),
        total: '10.00',
        lines: [EntryLine.new(account_code: 'ck', amount: '10.00')]
      )
      bs = BookSet.new(chart_of_accounts: chart, journals: [build_journal(items: [own_entry])])
      err = StringIO.new

      expect { described_class.validate_book_set(bs, stderr: err) }.not_to raise_error
      expect(err.string).to match(/Warning: Journal 'ck' entry on 2020-05-01.*'ck'.*net out/)
    end

    it 'reports reserved short_names, duplicate short_names, and duplicate text_file_names' do
      j1 = build_journal(short_name: 'Index', text_file_name: 'j1.txt')
      j2 = build_journal(short_name: 'ck', text_file_name: 'chart-of-accounts.txt')
      j3 = build_journal(short_name: 'CK', text_file_name: 'j1.txt')
      bs = BookSet.new(chart_of_accounts: chart, journals: [j1, j2, j3])

      expect { described_class.validate_book_set(bs) }.to raise_error(MultipleErrors) { |err|
        messages = err.errors.map(&:message)
        expect(messages).to include(
          match(/conflicts with a built-in report name/),
          match(/Duplicate journal @short_name 'CK'/),
          match(/Duplicate document text_file_name 'chart-of-accounts\.txt'/),
          match(/Duplicate document text_file_name 'j1\.txt'/)
        )
      }
    end

    it 'reports unknown account codes (with suggestions) and out-of-range dates across a BookSet' do
      bad_entry = JournalEntry.new(
        date:  Date.iso8601('2021-01-05'),
        total: '10.00',
        lines: [EntryLine.new(account_code: 'supplis', amount: '10.00')]
      )
      j = build_journal(account_code: 'missing_acct', items: [bad_entry])
      bs = BookSet.new(chart_of_accounts: chart, journals: [j])

      expect { described_class.validate_book_set(bs) }.to raise_error(MultipleErrors) { |err|
        expect(err.errors.grep(AccountNotFoundError).size).to eq(2)
        expect(err.errors.grep(DateRangeError).size).to eq(1)
        messages = err.errors.map(&:message)
        expect(messages).to include(
          match(/Account code 'missing_acct' at journals\[0\]\.account_code/),
          match(/2021-01-05 is not within this data set's period/),
          match(/Account code 'supplis'.*Did you mean 'supplies'\?/)
        )
      }
    end
  end
end
