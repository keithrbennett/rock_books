# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'ostruct'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'
require_relative '../../../../lib/rock_books/reports/book_set_reporter'

RSpec.describe RockBooks::BookSetReporter do
  let(:sample_input_dir)   do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_receipt_dir) { File.expand_path('../../../../sample_data/minimal/receipts', __dir__) }

  it 'generates TXT, HTML, and PDF reports and index.html for sample_data/minimal' do
    Dir.mktmpdir do |output_dir|
      run_options = OpenStruct.new(
        input_dir:         sample_input_dir,
        output_dir:        output_dir,
        receipt_dir:       sample_receipt_dir,
        extra_output_line: true,
        do_receipts:       true
      )

      book_set = RockBooks::BookSetLoader.load(run_options)
      suppress_io do
        reporter = described_class.new(book_set)
        reporter.generate
      end

      %w[balance_sheet income_statement receipts all_txns_by_date all_txns_by_amount
        all_txns_by_acct].each do |name|
        expect(File.exist?(File.join(output_dir, 'txt', "#{name}.txt"))).to be true
        expect(File.exist?(File.join(output_dir, 'html', "#{name}.html"))).to be true
        pdf_path = File.join(output_dir, 'pdf', "#{name}.pdf")
        expect(File.exist?(pdf_path)).to be true
        expect(File.binread(pdf_path).start_with?('%PDF-')).to be true
      end

      expect(File.exist?(File.join(output_dir, 'txt', 'single-account', 'acct_ck.hsbc.txt'))).to be true
      expect(File.exist?(File.join(output_dir, 'html', 'single-account', 'acct_ck.hsbc.html'))).to be true
      expect(File.exist?(File.join(output_dir, 'pdf', 'single-account', 'acct_ck.hsbc.pdf'))).to be true

      index_html = File.read(File.join(output_dir, 'html', 'index.html'))
      expect(index_html).to include('Balance Sheet')
      expect(index_html).to include('Income Statement')
      expect(index_html).to include('acct_ck.hsbc.html')

      balance_sheet_txt = File.read(File.join(output_dir, 'txt', 'balance_sheet.txt'))
      expect(balance_sheet_txt).to include('Balance Sheet')
      expect(balance_sheet_txt).to include('XYZ Consulting, Inc.')
    end
  end

  it 'formats split journal entries with descriptions in JournalReport' do
    chart = RockBooks::ChartOfAccounts.from_string(<<~CHART)
      @doc_type: chart_of_accounts
      @title: 2020 Chart
      @entity: Test Corp
      @start_date: 2020-01-01
      @end_date: 2020-12-31
      ck   A Checking
      sup  E Supplies
      ship E Shipping
    CHART

    journal = RockBooks::Journal.from_string(chart, <<~JOURNAL)
      @doc_type: journal
      @title: Checking Journal
      @short_name: ck
      @account_code: ck

      2020-05-01 30.00 sup 20.00 ship 10.00
      Office Depot split order
    JOURNAL

    opts = OpenStruct.new(extra_output_line: true)
    book_set = RockBooks::BookSet.new(opts, chart, [journal])
    context = RockBooks::ReportContext.new(book_set)
    data = RockBooks::JournalData.new(journal, context, nil).fetch
    report = RockBooks::JournalReport.new(data, context, nil).generate

    expect(report).to include('Office Depot split order')
    expect(report).to include('Supplies')
    expect(report).to include('Shipping')
  end
end
