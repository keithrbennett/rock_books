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
      expected = [
        AcctAmount.new(test_date, '101', -7.89),
        AcctAmount.new(test_date, '701', 7.89),
      ]
      builder = create_journal_entry_builder("#{test_date}  7.89  701")
      actual = builder.build

      expect(actual.acct_amounts[0]).to eq(expected[0])
      expect(actual.acct_amounts[1]).to eq(expected[1])
      expect(actual.acct_amounts).to eq(expected)
    end

    it 'parses account tokens correctly with pairs' do
      expected = [
        AcctAmount.new(test_date, '101', -3.75),
        AcctAmount.new(test_date, '701', 1.25),
        AcctAmount.new(test_date, '702', 2.50),
      ]
      builder = create_journal_entry_builder("#{test_date}  3.75  701  1.25  702  2.50")
      actual = builder.build.acct_amounts

      expect(actual).to eq(expected)
    end

    it 'raises an error when an even number of tokens greater than 0 is passed' do
      builder = create_journal_entry_builder("#{test_date}  7.89  701  7.89  702")
      expect { builder.build.acct_amounts }.to raise_error(IncorrectSequenceError)
    end

    it 'parses a general journal' do
      gj_filespec = File.join(File.dirname(__FILE__), 'samples', 'general_journal.txt')
      general_journal = Journal.from_file(Samples.chart_of_accounts, gj_filespec)
      acct_amounts = general_journal.entries.first.acct_amounts
      expect(acct_amounts.map(&:code)).to eq(%w[101 141 142 201 301])
      expect(acct_amounts.map(&:amount)).to eq([1000.00, 2500.00, -500.00, -800.00, -2200.00])
    end

    it 'raises a DateRangeError with a clear message when the date is out of range' do
      bad_date = Samples.chart_of_accounts.start_date - 1
      builder = create_journal_entry_builder("#{bad_date}  7.89  701  7.89  702")
      expect { builder.build }.to raise_error(DateRangeError) do |err|
        expect(err.to_s).to include('is not within this data set')
      end
    end

    it 'raises clear errors for missing @account_code, bad float, and bad date format' do
      no_acct_journal = Journal.from_string(Samples.chart_of_accounts, "@short_name: noacct\n")
      no_acct_builder = described_class.new(JournalEntryContext.new(no_acct_journal, 1,
        "#{test_date} 5.00 701"))
      expect { no_acct_builder.build }.to raise_error(RockBooks::Error, /@account_code/)

      bad_float_builder = create_journal_entry_builder("#{test_date}  not_a_num  701")
      expect { bad_float_builder.build }.to raise_error(RockBooks::Error, /Float conversion/)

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
