# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require 'ostruct'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'

RSpec.describe RockBooks::BookSetLoader do
  let(:sample_input_dir)   do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_receipt_dir) { File.expand_path('../../../../sample_data/minimal/receipts', __dir__) }

  def build_run_options(input_dir:, output_dir:, receipt_dir: sample_receipt_dir)
    OpenStruct.new(
      input_dir:         input_dir,
      output_dir:        output_dir,
      receipt_dir:       receipt_dir,
      extra_output_line: true,
      do_receipts:       true
    )
  end

  it 'loads a valid book set and supports BookSet queries and all_reports' do
    Dir.mktmpdir do |out_dir|
      opts = build_run_options(input_dir: sample_input_dir, output_dir: out_dir)
      book_set = described_class.load(opts)

      expect(book_set).to be_a(RockBooks::BookSet)
      expect(book_set.chart_of_accounts.entity).to eq('XYZ Consulting, Inc.')
      expect(book_set.jnames).to contain_exactly('ck.hsbc.disb', 'general', 'hsbc_visa')
      expect(book_set.all_entries).not_to be_empty
      expect(book_set.all_acct_amounts).not_to be_empty
      expect(book_set.extra_output_line).to be true

      reports = book_set.all_reports
      expect(reports.keys).to contain_exactly(:bs_is, :journals, :txn_reports, :single_accounts, :receipts)
    end
  end

  it 'sorts the entries once per order, sharing frozen arrays with the report data' do
    Dir.mktmpdir do |out_dir|
      book_set = described_class.load(build_run_options(input_dir: sample_input_dir, output_dir: out_dir))
      allow(RockBooks::JournalEntry).to receive(:sorted_by_date).and_call_original
      allow(RockBooks::JournalEntry).to receive(:sorted_by_amount_descending).and_call_original

      expect(book_set.all_entries).to be_frozen
      expect(book_set.all_entries_by_amount).to be_frozen
      expect(book_set.all_entries_by_amount).to match_array(book_set.all_entries)
      expect(book_set.all_acct_amounts).not_to be_empty
      reports = book_set.all_reports

      expect(RockBooks::JournalEntry).to have_received(:sorted_by_date).once
      expect(RockBooks::JournalEntry).to have_received(:sorted_by_amount_descending).once
      by_date = reports[:txn_reports][:by_date]
      by_amount = reports[:txn_reports][:by_amount]
      expect(by_date[:entries]).to equal(book_set.all_entries)
      expect(by_amount[:entries]).to equal(book_set.all_entries_by_amount)
      expect(by_amount[:totals].keys).to eq(by_date[:totals].keys)
    end
  end

  it 'reads each input file only once when loading' do
    Dir.mktmpdir do |out_dir|
      opts = build_run_options(input_dir: sample_input_dir, output_dir: out_dir)
      input_files = Dir[File.join(sample_input_dir, '*.txt')]
      allow(File).to receive(:readlines).and_call_original

      described_class.load(opts)

      input_files.each do |filespec|
        expect(File).to have_received(:readlines).with(filespec, any_args).once
      end
    end
  end

  it 'raises RockBooks::Error when chart of accounts is missing' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'j.txt'), "@doc_type: journal\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /Chart of accounts file not found/)
    end
  end

  it 'raises RockBooks::Error when more than one chart of accounts exists' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'c1.txt'), "@doc_type: chart_of_accounts\n")
      File.write(File.join(dir, 'c2.txt'), "@doc_type: chart_of_accounts\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /Expected only 1 chart of accounts/)
    end
  end

  it 'raises RockBooks::Error (not NameError) when no journal files exist' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
      CHART
      File.write(File.join(dir, 'unrelated.txt'), "no doc type header\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /No journal files found in directory/)
    end
  end

  it 'raises RockBooks::Error on duplicate or missing journal short_name or title' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
      CHART
      opts = build_run_options(input_dir: dir, output_dir: dir)

      File.write(File.join(dir, 'j1.txt'), "@doc_type: journal\n@title: J1\n@short_name: Visa\n")
      File.write(File.join(dir, 'j2.txt'), "@doc_type: journal\n@title: J2\n@short_name: visa\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /Duplicate journal @short_name 'visa'/)

      File.delete(File.join(dir, 'j2.txt'))
      File.write(File.join(dir, 'j1.txt'), "@doc_type: journal\n@title: J1\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /missing a required @short_name/)

      File.write(File.join(dir, 'j1.txt'), "  @doc_type:journal\n@short_name: j1\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /missing a required @title/)

      File.write(File.join(dir, 'j1.txt'), "@doc_type: journal\n@title: J1\n@short_name: Index\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /conflicts with a built-in report name/)
    end
  end
end
