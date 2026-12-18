# frozen_string_literal: true

require 'stringio'
require_relative '../../../spec_helper'
require_relative '../../../../lib/rock_books/documents/chart_of_accounts'
require_relative '../../../../lib/rock_books/text/journal_parser'

module RockBooks
  RSpec.describe Text::JournalParser do
    let(:sample_dir) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
    end
    let(:chart) { ChartOfAccounts.from_file(File.join(sample_dir, '2018-xyz-chart-of-accounts.txt')) }

    it 'preserves blank lines and comments as TextBlocks, sets text_file_name, and separates receipts' do
      visa = described_class.parse_file(chart, File.join(sample_dir, '2018-xyz-visa-journal.txt'))

      expect(visa).to be_frozen
      expect(visa.text_file_name).to eq('2018-xyz-visa-journal.txt')
      expect(visa.items.first).to eq(TextBlock.new(text: "\n"))
      expect(visa.items.last).to eq(TextBlock.new(text: "\n\n"))
      expect(visa.entries.size).to eq(6)

      first = visa.entries.first
      expect(first.date).to eq(Date.iso8601('2018-01-01'))
      expect(first.total).to eql(BigDecimal('257.25'))
      expect(first.lines).to eq([EntryLine.new(account_code: 'supplies', amount: '257.25')])
      expect(first.description).to eq('Office Supplies')
      expect(first.receipts).to eq(['01/2018-01-01-sample-receipt.jpg'])
      expect(first.description_with_receipts)
        .to eq("Office Supplies\nReceipt: 01/2018-01-01-sample-receipt.jpg\n")
    end

    it 'attaches description/Receipt lines across interior comments and places the comment after the entry' do
      text = <<~JOURNAL
        @doc_type: journal
        @title: Checking
        @short_name: ck
        @account_code: ck.hsbc

        2018-01-01 25.00 supplies
        Receipt: 01/first.pdf
        # audit comment inside entry
        Office supplies note
        Receipt: 01/second.pdf

        2018-01-02 10.00 ship.exp
      JOURNAL

      journal = described_class.parse_string(chart, text)
      expect(journal.items.size).to eq(4)
      expect(journal.items[0]).to eq(TextBlock.new(text: "\n"))
      expect(journal.items[1]).to eq(
        JournalEntry.new(
          date:        Date.iso8601('2018-01-01'),
          total:       '25.00',
          lines:       [EntryLine.new(account_code: 'supplies', amount: '25.00')],
          description: 'Office supplies note',
          receipts:    ['01/first.pdf', '01/second.pdf']
        )
      )
      expect(journal.items[2]).to eq(TextBlock.new(text: "# audit comment inside entry\n\n"))
      expect(journal.items[3].date).to eq(Date.iso8601('2018-01-02'))
    end

    it 'supports multiple mid-body @date_prefix directives and full YYYY-MM-DD dates' do
      text = <<~JOURNAL
        @doc_type: journal
        @title: Checking
        @short_name: ck
        @account_code: ck.hsbc
        @date_prefix: 2018-01-

        05 10.00 supplies
        2018-03-15 20.00 ship.exp

        @date_prefix: 2018-02-
        10 30.00 supplies
      JOURNAL

      journal = described_class.parse_string(chart, text)
      expect(journal.entries.map(&:date)).to eq([
        Date.iso8601('2018-01-05'),
        Date.iso8601('2018-03-15'),
        Date.iso8601('2018-02-10'),
      ])
    end

    it 'rejects duplicate, late, missing, and forbidden journal headers' do
      dup_title = <<~JOURNAL
        @doc_type: journal
        @title: First
        @title: Second
        @short_name: ck
        @account_code: ck.hsbc
      JOURNAL
      expect { described_class.parse_string(chart, dup_title) }
        .to raise_error(Error, /Duplicate @title directive \(line 3\); first defined on line 2/)

      late_side = <<~JOURNAL
        @doc_type: journal
        @title: Checking
        @short_name: ck
        @account_code: ck.hsbc
        2018-01-05 10.00 supplies
        @debit_or_credit: credit
      JOURNAL
      expect { described_class.parse_string(chart, late_side) }
        .to raise_error(Error, /@debit_or_credit directive must appear before any transaction entries/)

      empty_no_acct = "@doc_type: journal\n@title: Checking\n@short_name: ck\n"
      expect { described_class.parse_string(chart, empty_no_acct) }
        .to raise_error(Error, /missing a required @account_code/)

      gen_with_acct = "@doc_type: general_journal\n@title: G\n@short_name: g\n@account_code: ck.hsbc\n"
      expect { described_class.parse_string(chart, gen_with_acct) }
        .to raise_error(Error, /General journal.*cannot specify @account_code/)

      gen_with_side = "@doc_type: general_journal\n@title: G\n@short_name: g\n@debit_or_credit: debit\n"
      expect { described_class.parse_string(chart, gen_with_side) }
        .to raise_error(Error, /General journal.*cannot specify @debit_or_credit/)
    end

    it 'emits a warning to stderr when a regular journal entry references its own account' do
      err = StringIO.new
      text = <<~JOURNAL
        @doc_type: journal
        @title: Checking
        @short_name: ck
        @account_code: ck.hsbc
        2018-01-05 10.00 ck.hsbc
      JOURNAL

      journal = described_class.parse_string(chart, text, stderr: err)
      expect(journal.entries.size).to eq(1)
      expect(journal.totals_by_account['ck.hsbc']).to eql(ZERO)
      expect(err.string).to match(/Warning:.*'ck'.*line 5.*2018-01-05.*'ck\.hsbc'.*net out/)
    end
  end
end
