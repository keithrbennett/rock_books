# frozen_string_literal: true

require 'date'

require_relative '../lib/rock_books/documents/journal_entry_builder'
require_relative 'samples'

module RockBooks
  RSpec.describe RockBooks::JournalEntryBuilder do
    let(:test_date) { Date.iso8601('2018-05-13') }

    def create_journal_entry_builder(data_line)
      journal_text = "@account_code: 101\n@short_name: sample_journal \n@debit_or_credit: debit"
      empty_journal = Journal.from_string(Samples.chart_of_accounts, journal_text)
      context = JournalEntryContext.new(empty_journal, 1, data_line)
      described_class.new(context)
    end

    it 'parses account tokens correctly with only account number' do
      builder = create_journal_entry_builder("#{test_date}  7.89  701")
      actual = builder.build

      expect(actual).to eq(
        JournalEntry.new(
          date:  test_date,
          total: '7.89',
          lines: [EntryLine.new(account_code: '701', amount: '7.89')]
        )
      )
      expanded = builder.journal.expand_entry(actual)
      expect(expanded.acct_amounts).to eq([
        AcctAmount.new(test_date, '101', -7.89),
        AcctAmount.new(test_date, '701', 7.89),
      ])
    end

    it 'parses account tokens correctly with pairs' do
      builder = create_journal_entry_builder("#{test_date}  3.75  701  1.25  702  2.50")
      actual = builder.build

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
      expect(builder.journal.expand_entry(actual).acct_amounts).to eq([
        AcctAmount.new(test_date, '101', -3.75),
        AcctAmount.new(test_date, '701', 1.25),
        AcctAmount.new(test_date, '702', 2.50),
      ])
    end

    it 'raises an error when an even number of tokens greater than 0 is passed' do
      builder = create_journal_entry_builder("#{test_date}  7.89  701  7.89  702")
      expect { builder.build }.to raise_error(IncorrectSequenceError)
    end

    it 'parses a general journal' do
      gj_filespec = File.join(File.dirname(__FILE__), 'samples', 'general_journal.txt')
      general_journal = Journal.from_file(Samples.chart_of_accounts, gj_filespec)
      acct_amounts = general_journal.expanded_entries.first.acct_amounts
      expect(acct_amounts.map(&:code)).to eq(%w[101 141 142 201 301])
      expect(acct_amounts.map(&:amount)).to eq([1000.00, 2500.00, -500.00, -800.00, -2200.00])
    end

    it 'raises a DateRangeError with a clear message when the date is out of range' do
      bad_date = Samples.chart_of_accounts.start_date - 1
      builder = create_journal_entry_builder("#{bad_date}  7.89  701")
      expect { builder.build }.to raise_error(DateRangeError) do |err|
        expect(err.to_s).to include('is not within this data set')
      end
    end

    it 'reports every error in the line' do
      builder = create_journal_entry_builder('2018-02-30  9.00  nope1  1.00  nope2  2.00')
      expect { builder.build }.to raise_error(MultipleErrors) { |error|
        expect(error.errors.map(&:class))
          .to eq([Error, AccountNotFoundError, AccountNotFoundError, TransactionNotBalancedError])
        expect(error.message).to match(/\A4 errors found:.*2018-02-30.*nope1.*nope2.*not balanced/m)
      }

      bad_amounts_builder = create_journal_entry_builder("#{test_date}  x1  nope  1.005")
      expect { bad_amounts_builder.build }.to raise_error(MultipleErrors) { |error|
        expect(error.message).to match(/3 errors.*'nope'.*invalid: 'x1'.*'1\.005' has more than 2/m)
      }
    end

    it 'does not report the amount as an unknown account when the total is omitted' do
      %w[1.00 1,234.56 37.5 7.999 1,234 .5].each do |amount|
        builder = create_journal_entry_builder("#{test_date}  701  #{amount}")
        expect { builder.build }
          .to raise_error(Error, /\ATotal amount is missing before account '701'/), amount
      end

      # a whole-dollar total that is also an account code, with an unknown account
      builder = create_journal_entry_builder("#{test_date}  701  799")
      expect { builder.build }.to raise_error(AccountNotFoundError, /'799'/)

      # an unknown account is still reported along with an invalid total
      { 'x' => 'nope', '1,234.56' => '799', 'y' => '799', 'x5.79' => '799' }.each do |total, code|
        builder = create_journal_entry_builder("#{test_date}  #{total}  #{code}")
        expect { builder.build }.to raise_error(MultipleErrors, /'#{code}'.*invalid: '#{total}'/m)
      end
    end

    it 'takes a whole number to be the amount when the chart has no numeric codes' do
      chart_lines = ['@doc_type: chart_of_accounts', '@title: T', '@entity: E', '@start_date: 2018-01-01',
        '@end_date: 2018-12-31', 'ck A Checking', 'supplies E Supplies']
      %w[supplies supplis new_code].each do |code|
        journal_text = "@account_code: ck\n2018-05-01 #{code} 5\n"
        expect { Journal.from_string(ChartOfAccounts.from_lines(chart_lines), journal_text) }
          .to raise_error(Error, /Total amount is missing before account '#{code}'/), code
      end

      # with no valid accounts at all
      chart = ChartOfAccounts.from_lines(chart_lines[0..-3], error_collector: ErrorCollector.new)
      expect { Journal.from_string(chart, "@account_code: ck\n2018-05-01 supplies 1.00\n") }
        .to raise_error(Error, /\ATotal amount is missing before account 'supplies'/)
    end

    it 'reports an omitted total when the chart line of the account is in error' do
      chart_lines = ['@doc_type: chart_of_accounts', '@title: T', '@entity: E', '@start_date: 2018-01-01',
        '@end_date: 2018-12-31', '101 A Checking', '701 Z Office']
      chart = ChartOfAccounts.from_lines(chart_lines, error_collector: ErrorCollector.new)
      expect { Journal.from_string(chart, "@account_code: 101\n2018-05-01 701 1.00\n") }
        .to raise_error(Error, /\ATotal amount is missing before account '701'/)
    end

    it 'raises clear errors for missing @account_code, non-numeric amount, and bad date format' do
      no_acct_journal = Journal.from_string(Samples.chart_of_accounts, "@short_name: noacct\n")
      no_acct_builder = described_class.new(JournalEntryContext.new(no_acct_journal, 1,
        "#{test_date} 5.00 701"))
      expect { no_acct_builder.build }.to raise_error(RockBooks::Error, /@account_code/)

      bad_amount_builder = create_journal_entry_builder("#{test_date}  not_a_num  701")
      expect { bad_amount_builder.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      # Valid amounts before the bad one are shown as originally entered, not in BigDecimal notation.
      # (An even token count is needed to get past the token sequence check to amount conversion.)
      later_bad_amount_builder = create_journal_entry_builder("#{test_date}  5.00  701  1.00  702  oops")
      expect { later_bad_amount_builder.build }.to raise_error(RockBooks::Error, /Amount conversion/) do |err|
        expect(err).not_to be_a(IncorrectSequenceError)
        expect(err.message).to include('"5.00"', '"1.00"', '"oops"')
        expect(err.message).not_to include('0.5e1', '0.1e1')
      end

      %w[1e2 1e100000 1_000 0x10 1. .5 1,000].each do |amount|
        builder = create_journal_entry_builder("#{test_date}  #{amount}  701")
        expect { builder.build }.to raise_error(RockBooks::Error, /Amount conversion/), amount
      end
      expect(create_journal_entry_builder("#{test_date}  +5.00  701").build.lines.last.amount)
        .to eq(BigDecimal('5'))

      sub_cent_builder = create_journal_entry_builder("#{test_date}  1.005  701")
      expect { sub_cent_builder.build }
        .to raise_error(RockBooks::Error, /Amount '1\.005' has more than 2 decimal places/)

      trailing_zero_builder = create_journal_entry_builder("#{test_date}  1.250  701")
      trailing_zero_amounts = trailing_zero_builder.build.lines.map { |entry_line| entry_line.amount.abs }
      expect(trailing_zero_amounts).to all(eq(BigDecimal('1.25')))

      nan_builder = create_journal_entry_builder("#{test_date}  NaN  701")
      expect { nan_builder.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      inf_builder = create_journal_entry_builder("#{test_date}  Infinity  701")
      expect { inf_builder.build }.to raise_error(RockBooks::Error, /Amount conversion/)

      bad_date_len_builder = create_journal_entry_builder('2018-5-1  5.00  701')
      expect { bad_date_len_builder.build }
        .to raise_error(RockBooks::Error, /YYYY-MM-DD in journal 'sample_journal', line 1/)

      bad_date_val_builder = create_journal_entry_builder('2018-99-99  5.00  701')
      expect { bad_date_val_builder.build }.to raise_error(RockBooks::Error, /YYYY-MM-DD/)

      untitled_journal = Journal.from_string(Samples.chart_of_accounts, "@account_code: 101\n")
      untitled_builder = described_class.new(JournalEntryContext.new(untitled_journal, 2,
        '2018-99-99  5.00  701'))
      expect { untitled_builder.build }
        .to raise_error(RockBooks::Error, /YYYY-MM-DD in journal '\(untitled\)', line 2/)
    end
  end
end
