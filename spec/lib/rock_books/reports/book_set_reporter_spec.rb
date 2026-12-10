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
      # The index page is self-contained, so it works offline: no scripts, external stylesheets,
      # frames, plugins, or CSS imports. Images are allowed, but only from local paths.
      expect(index_html).not_to match(/<script|<link|<iframe|<object|<embed|@import/i)
      expect(index_html).not_to match(%r{\ssrc\s*=\s*["']?(?:https?:)?//|url\(\s*["']?(?:https?:)?//}i)

      balance_sheet_txt = File.read(File.join(output_dir, 'txt', 'balance_sheet.txt'))
      expect(balance_sheet_txt).to include('Balance Sheet')
      expect(balance_sheet_txt).to include('XYZ Consulting, Inc.')

      # The generated text reports (including all amount and total formatting) must match the
      # tracked sample reports, apart from the generation timestamp and version (checked separately).
      # If an intentional output change makes this fail, regenerate sample_data/minimal/rockbooks-reports.
      expect(balance_sheet_txt).to include("by RockBooks version #{RockBooks::VERSION}")
      normalize = ->(text) { text.gsub(/^\s*(Generated at|by RockBooks version) .*$/, '') }
      expected_dir = File.join(sample_input_dir, '..', 'rockbooks-reports', 'txt')
      expected_files = Dir.glob('**/*.txt', base: expected_dir).sort
      expect(Dir.glob('**/*.txt', base: File.join(output_dir, 'txt')).sort).to eq(expected_files)
      expected_files.each do |file|
        actual = normalize.(File.read(File.join(output_dir, 'txt', file)))
        expected = normalize.(File.read(File.join(expected_dir, file)))
        expect(actual).to eq(expected), "#{file} differs from the tracked sample report"
      end
    end
  end

  it 'produces byte-identical reports on every run when the report time is set' do
    Dir.mktmpdir do |base_dir|
      output_dirs = %w[run1 run2].map { |name| File.join(base_dir, name) }
      output_dirs.each do |output_dir|
        run_options = OpenStruct.new(
          input_dir:         sample_input_dir,
          output_dir:        output_dir,
          receipt_dir:       sample_receipt_dir,
          extra_output_line: true,
          do_receipts:       true
        )
        book_set = RockBooks::BookSetLoader.load(run_options)
        report_time = Time.utc(2019, 1, 1) # as in bin/regenerate-sample-reports
        suppress_io { described_class.new(book_set, report_time: report_time).generate }
      end

      balance_sheet_txt = File.read(File.join(output_dirs.first, 'txt', 'balance_sheet.txt'))
      expect(balance_sheet_txt).to include('Generated at 2019-01-01 00:00:00 UTC')
      expect(balance_sheet_txt).not_to include('UTC (')

      list_files = ->(dir) { Dir.glob('**/*', base: dir).reject { |f| File.directory?(File.join(dir, f)) } }
      files = list_files.(output_dirs.first)
      expect(files).to include('pdf/balance_sheet.pdf', 'html/index.html')
      expect(list_files.(output_dirs.last)).to match_array(files)
      files.each do |file|
        contents = output_dirs.map { |dir| File.binread(File.join(dir, file)) }
        expect(contents.first).to eq(contents.last), "#{file} differs between runs"
      end
    end
  end

  it 'records the current time as the report time by default, once for all reports' do
    run_options = OpenStruct.new(input_dir: sample_input_dir, extra_output_line: true, do_receipts: false)
    context = described_class.new(RockBooks::BookSetLoader.load(run_options)).context
    expect(context.report_time).to be_within(5).of(Time.now)
    expect(context.report_time).to equal(context.report_time)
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

  it 'formats both legs of 2-line entries in a general_journal report' do
    chart = RockBooks::ChartOfAccounts.from_string(<<~CHART)
      @doc_type: chart_of_accounts
      @title: 2020 Chart
      @entity: Test Corp
      @start_date: 2020-01-01
      @end_date: 2020-12-31
      ck   A Checking
      eq   O Owner Equity
    CHART

    journal = RockBooks::Journal.from_string(chart, <<~JOURNAL)
      @doc_type: general_journal
      @title: General Journal
      @short_name: gen

      2020-01-01 ck 500.00 eq -500.00
      Initial capital contribution
    JOURNAL

    opts = OpenStruct.new(extra_output_line: true)
    book_set = RockBooks::BookSet.new(opts, chart, [journal])
    context = RockBooks::ReportContext.new(book_set)
    data = RockBooks::JournalData.new(journal, context, nil).fetch
    report = RockBooks::JournalReport.new(data, context, nil).generate

    entries_section = report.split('Totals').first
    expect(entries_section).to include('Checking')
    expect(entries_section).to include('Owner Equity')
    expect(entries_section).to include('Initial capital contribution')
    expect(report).not_to include('Amounts shown are s to specified accounts')
  end

  it 'skips receipts report when do_receipts is false and HTML-escapes report content' do
    Dir.mktmpdir do |output_dir|
      chart = RockBooks::ChartOfAccounts.from_string(<<~CHART)
        @doc_type: chart_of_accounts
        @title: 2020 Chart
        @entity: Evil -- <script>alert(1)</script> --- Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck   A Checking
        sup  E Supplies & <Hardware>
      CHART

      journal = RockBooks::Journal.from_string(chart, <<~JOURNAL)
        @doc_type: journal
        @title: Checking <Journal>
        @short_name: acct_ck
        @account_code: ck

        2020-05-01 30.00 sup
        <b>Receipt note</b>
      JOURNAL

      run_options = OpenStruct.new(
        output_dir:        output_dir,
        receipt_dir:       output_dir,
        extra_output_line: true,
        do_receipts:       false
      )
      book_set = RockBooks::BookSet.new(run_options, chart, [journal])
      reporter = nil
      suppress_io do
        reporter = described_class.new(book_set)
        reporter.generate
      end

      expect(reporter.get_all_report_data).not_to have_key(:receipts)
      expect(File.exist?(File.join(output_dir, 'txt', 'receipts.txt'))).to be false
      expect(File.exist?(File.join(output_dir, 'html', 'receipts.html'))).to be false

      # Journal short_name starting with acct_ is written to top-level html/, not single-account/
      expect(File.exist?(File.join(output_dir, 'html', 'acct_ck.html'))).to be true
      expect(File.exist?(File.join(output_dir, 'html', 'single-account', 'acct_ck.html'))).to be true

      index_html = File.read(File.join(output_dir, 'html', 'index.html'))
      expect(index_html).not_to include('<script>alert(1)</script>')
      expect(index_html).to include('&lt;script&gt;alert(1)&lt;/script&gt;')
      expect(index_html).to include('Checking &lt;Journal&gt;')
      expect(index_html).not_to include('receipts.html')
      expect(index_html).not_to include('<details id="other"')
      comment_body = index_html[/<!--(.*?)-->/m, 1]
      expect(comment_body).not_to include('--')

      journal_html = File.read(File.join(output_dir, 'html', 'acct_ck.html'))
      expect(journal_html).not_to include('<b>Receipt note</b>')
      expect(journal_html).to include('&lt;b&gt;Receipt note&lt;/b&gt;')

      # Programmatic callers omitting do_receipts (nil or Struct without do_receipts) get receipts enabled
      expect(RockBooks.receipts_enabled?(Struct.new(:output_dir).new(output_dir))).to be true
      Dir.mktmpdir do |nil_out_dir|
        nil_opts = OpenStruct.new(output_dir: nil_out_dir, receipt_dir: nil_out_dir, extra_output_line: true)
        nil_book_set = RockBooks::BookSet.new(nil_opts, chart, [journal])
        nil_reporter = nil
        suppress_io do
          nil_reporter = described_class.new(nil_book_set)
          nil_reporter.generate
        end
        expect(nil_reporter.get_all_report_data).to have_key(:receipts)
        nil_index = File.read(File.join(nil_out_dir, 'html', 'index.html'))
        expect(nil_index).to include('receipts.html')
        expect(nil_index).to include('<details id="other"')
      end

      # TextReportHelper raises RockBooks::Error for an unknown account code
      helper_host = Class.new do
        include RockBooks::TextReportHelper

        attr_reader :context

        def initialize(context)
          @context = context
        end
      end.new(RockBooks::ReportContext.new(book_set))
      expect { helper_host.account_code_name_type_string_for_code('missing_code') }
        .to raise_error(RockBooks::Error, /Account for code missing_code not found/)
    end
  end
end
