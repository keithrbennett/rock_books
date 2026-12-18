# frozen_string_literal: true

require 'date'
require 'stringio'
require_relative '../../../spec_helper'
require_relative '../../../samples'
require_relative '../../../../lib/rock_books/documents/journal'
require_relative '../../../../lib/rock_books/text/chart_of_accounts_parser'
require_relative '../../../../lib/rock_books/text/entry_line_parser'
require_relative '../../../../lib/rock_books/text/journal_parser'
require_relative '../../../../lib/rock_books/types/acct_amount'
require_relative '../../../../lib/rock_books/types/entry_line'
require_relative '../../../../lib/rock_books/types/journal_entry_context'

module RockBooks
  RSpec.describe Text::EntryLineParser do
    let(:test_date) { Date.iso8601('2018-05-13') }

    def build_parser_state(chart: Samples.chart_of_accounts, doc_type: 'journal', title: 'Sample Journal',
      short_name: 'sample_journal', account_code: '101', debit_or_credit: :debit, date_prefix: '')
      lines = []
      lines << "@doc_type: #{doc_type}" if doc_type
      lines << "@title: #{title}" if title
      lines << "@short_name: #{short_name}" if short_name
      lines << "@account_code: #{account_code}" if account_code
      lines << "@debit_or_credit: #{debit_or_credit}" if debit_or_credit
      lines << "@date_prefix: #{date_prefix}" unless date_prefix.empty?

      state = Text::JournalParser.new(chart, lines)
      lines.each_with_index do |line, idx|
        state.send(:parse_line, JournalEntryContext.new(state, idx + 1, line))
      end
      state
    end

    def create_entry_line_parser(data_line, stderr: $stderr, **state_opts)
      state = build_parser_state(**state_opts)
      context = JournalEntryContext.new(state, 1, data_line)
      described_class.new(context, stderr: stderr)
    end

    it 'parses single-account shortcut tokens and expands via Journal' do
      parser = create_entry_line_parser("#{test_date}  7.89  701")
      actual = parser.build

      expect(actual).to eq(
        JournalEntry.new(
          date:  test_date,
          total: '7.89',
          lines: [EntryLine.new(account_code: '701', amount: '7.89')]
        )
      )

      journal = Journal.new(
        doc_type:        'journal',
        title:           'Sample',
        short_name:      'sample_journal',
        account_code:    '101',
        debit_or_credit: :debit,
        items:           [actual]
      )
      expect(journal.expand_entry(actual).acct_amounts).to eq([
        AcctAmount.new(test_date, '101', '-7.89'),
        AcctAmount.new(test_date, '701', '7.89'),
      ])
    end

    it 'parses split account tokens correctly with pairs' do
      parser = create_entry_line_parser("#{test_date}  3.75  701  1.25  702  2.50")
      actual = parser.build

      expect(actual).to eq(
        JournalEntry.new(
          date:  test_date,
          total: '3.75',
          lines: [
            EntryLine.new(account_code: '701', amount: '1.25'),
            EntryLine.new(account_code: '702', amount: '2.50'),
          ]
        )
      )
    end

    it 'accepts full YYYY-MM-DD dates even when a @date_prefix is active' do
      parser = create_entry_line_parser('2018-06-01  7.89  701', date_prefix: '2018-05-')
      expect(parser.build.date).to eq(Date.iso8601('2018-06-01'))

      short_parser = create_entry_line_parser('02  7.89  701', date_prefix: '2018-05-')
      expect(short_parser.build.date).to eq(Date.iso8601('2018-05-02'))
    end

    it 'rejects empty and date-only entry lines in both regular and general journals' do
      expect { create_entry_line_parser(test_date.to_s).build }
        .to raise_error(IncorrectSequenceError, /line #1/)
      expect { create_entry_line_parser("#{test_date}  0.00").build }
        .to raise_error(IncorrectSequenceError, /line #1/)
      expect do
        create_entry_line_parser(test_date.to_s, doc_type: 'general_journal',
          account_code: nil, debit_or_credit: nil).build
      end.to raise_error(IncorrectSequenceError, /line #1/)
    end

    it 'raises an error when an even number of tokens greater than 2 is passed in a regular journal' do
      parser = create_entry_line_parser("#{test_date}  7.89  701  7.89  702")
      expect { parser.build }.to raise_error(IncorrectSequenceError)
    end

    it 'warns on stderr when a regular journal entry references its own account, and still loads' do
      err = StringIO.new
      parser = create_entry_line_parser("#{test_date}  50.00  101", stderr: err)
      entry = parser.build

      expect(entry.lines).to eq([EntryLine.new(account_code: '101', amount: '50.00')])
      expect(err.string).to match(/Warning:.*sample_journal.*line 1.*2018-05-13.*'101'.*net out/)
    end

    it 'parses a general journal' do
      gj_filespec = File.join(__dir__, '../../../samples/general_journal.txt')
      general_journal = Journal.from_file(Samples.chart_of_accounts, gj_filespec)
      acct_amounts = general_journal.expanded_entries.first.acct_amounts
      expect(acct_amounts.map(&:code)).to eq(%w[101 141 142 201 301])
      expect(acct_amounts.map(&:amount)).to eq([1000.00, 2500.00, -500.00, -800.00, -2200.00])
    end

    it 'raises a DateRangeError with a clear message when the date is out of range' do
      bad_date = Samples.chart_of_accounts.start_date - 1
      parser = create_entry_line_parser("#{bad_date}  7.89  701")
      expect { parser.build }.to raise_error(DateRangeError) do |err|
        expect(err.to_s).to include('is not within this data set')
      end
    end

    it 'reports every error in the line' do
      parser = create_entry_line_parser('2018-02-30  9.00  nope1  1.00  nope2  2.00')
      expect { parser.build }.to raise_error(MultipleErrors) { |error|
        expect(error.errors.map(&:class))
          .to eq([Error, AccountNotFoundError, AccountNotFoundError, TransactionNotBalancedError])
        expect(error.message).to match(/\A4 errors found:.*2018-02-30.*nope1.*nope2.*not balanced/m)
      }

      bad_amounts_parser = create_entry_line_parser("#{test_date}  x1  nope  1.005")
      expect { bad_amounts_parser.build }.to raise_error(MultipleErrors) { |error|
        expect(error.message).to match(/3 errors.*'nope'.*invalid: 'x1'.*'1\.005' has more than 2/m)
      }
    end

    it 'does not report the amount as an unknown account when the total is omitted' do
      %w[1.00 1,234.56 37.5 7.999 1,234 .5].each do |amount|
        parser = create_entry_line_parser("#{test_date}  701  #{amount}")
        expect { parser.build }
          .to raise_error(Error, /\ATotal amount is missing before account '701'/), amount
      end

      parser = create_entry_line_parser("#{test_date}  701  799")
      expect { parser.build }.to raise_error(AccountNotFoundError, /'799'/)

      { 'x' => 'nope', '1,234.56' => '799', 'y' => '799', 'x5.79' => '799' }.each do |total, code|
        parser = create_entry_line_parser("#{test_date}  #{total}  #{code}")
        expect { parser.build }.to raise_error(MultipleErrors, /'#{code}'.*invalid: '#{total}'/m)
      end
    end

    it 'takes a whole number to be the amount when the chart has no numeric codes' do
      chart_lines = ['@doc_type: chart_of_accounts', '@title: T', '@entity: E', '@start_date: 2018-01-01',
        '@end_date: 2018-12-31', 'ck A Checking', 'supplies E Supplies']
      chart = Text::ChartOfAccountsParser.parse(chart_lines)
      %w[supplies supplis new_code].each do |code|
        journal_text = "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n" \
          "2018-05-01 #{code} 5\n"
        expect { Journal.from_string(chart, journal_text) }
          .to raise_error(Error, /Total amount is missing before account '#{code}'/), code
      end

      chart_res = Text::ChartOfAccountsParser.parse(chart_lines[0..-3],
        error_collector: ErrorCollector.new)
      expect do
        Journal.from_string(chart_res.lookup,
          "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n2018-05-01 supplies 1.00\n")
      end.to raise_error(Error, /\ATotal amount is missing before account 'supplies'/)
    end

    it 'reports an omitted total when the chart line of the account is in error' do
      chart_lines = ['@doc_type: chart_of_accounts', '@title: T', '@entity: E', '@start_date: 2018-01-01',
        '@end_date: 2018-12-31', '101 A Checking', '701 Z Office']
      chart_res = Text::ChartOfAccountsParser.parse(chart_lines, error_collector: ErrorCollector.new)
      expect do
        Journal.from_string(chart_res.lookup,
          "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: 101\n2018-05-01 701 1.00\n")
      end.to raise_error(Error, /\ATotal amount is missing before account '701'/)
    end

    it 'raises clear errors for missing @account_code, non-numeric amount, and bad date format' do
      no_acct_parser = create_entry_line_parser("#{test_date} 5.00 701",
        account_code: nil, debit_or_credit: nil)
      expect { no_acct_parser.build }.to raise_error(RockBooks::Error, /@account_code/)

      bad_amount_parser = create_entry_line_parser("#{test_date}  not_a_num  701")
      expect { bad_amount_parser.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      later_bad_amount_parser = create_entry_line_parser("#{test_date}  5.00  701  1.00  702  oops")
      expect { later_bad_amount_parser.build }.to raise_error(RockBooks::Error, /Amount conversion/) do |err|
        expect(err).not_to be_a(IncorrectSequenceError)
        expect(err.message).to include('"5.00"', '"1.00"', '"oops"')
        expect(err.message).not_to include('0.5e1', '0.1e1')
      end

      %w[1e2 1e100000 1_000 0x10 1. .5 1,000].each do |amount|
        parser = create_entry_line_parser("#{test_date}  #{amount}  701")
        expect { parser.build }.to raise_error(RockBooks::Error, /Amount conversion/), amount
      end
      expect(create_entry_line_parser("#{test_date}  +5.00  701").build.lines.last.amount)
        .to eq(BigDecimal('5'))

      sub_cent_parser = create_entry_line_parser("#{test_date}  1.005  701")
      expect { sub_cent_parser.build }
        .to raise_error(RockBooks::Error, /Amount '1\.005' has more than 2 decimal places/)

      trailing_zero_parser = create_entry_line_parser("#{test_date}  1.250  701")
      trailing_zero_amounts = trailing_zero_parser.build.lines.map { |entry_line| entry_line.amount.abs }
      expect(trailing_zero_amounts).to all(eq(BigDecimal('1.25')))

      nan_parser = create_entry_line_parser("#{test_date}  NaN  701")
      expect { nan_parser.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      inf_parser = create_entry_line_parser("#{test_date}  Infinity  701")
      expect { inf_parser.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      bad_date_len_parser = create_entry_line_parser('2018-5-1  5.00  701')
      expect { bad_date_len_parser.build }
        .to raise_error(RockBooks::Error, /YYYY-MM-DD in journal 'Sample Journal', line 1/)

      bad_date_val_parser = create_entry_line_parser('2018-99-99  5.00  701')
      expect { bad_date_val_parser.build }.to raise_error(RockBooks::Error, /YYYY-MM-DD/)

      untitled_state = build_parser_state(title: nil, short_name: nil)
      untitled_parser = described_class.new(
        JournalEntryContext.new(untitled_state, 2, '2018-99-99  5.00  701')
      )
      expect { untitled_parser.build }
        .to raise_error(RockBooks::Error, /YYYY-MM-DD in journal '\(untitled\)', line 2/)
    end
  end
end
