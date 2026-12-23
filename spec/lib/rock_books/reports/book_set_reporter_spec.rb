# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tmpdir'
require 'ostruct'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'
require_relative '../../../../lib/rock_books/reports/book_set_reporter'

RSpec.describe RockBooks::BookSetReporter do
  let(:sample_input_dir)   do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_receipt_dir) { File.expand_path('../../../../sample_data/minimal/receipts', __dir__) }

  def run_options_for(output_dir, do_receipts: true)
    OpenStruct.new(
      input_dir:         sample_input_dir,
      output_dir:        output_dir,
      receipt_dir:       sample_receipt_dir,
      extra_output_line: true,
      do_receipts:       do_receipts
    )
  end

  # generate creates the reporter's progress bar, which captures $stderr at that
  # moment, so run generate inside suppress_output (constructing the reporter needn't be).
  def build_reporter(output_dir, formats: nil)
    opts = run_options_for(output_dir, do_receipts: false)
    described_class.new(
      RockBooks::BookSetLoader.load(opts),
      run_options: opts,
      formats:     formats
    )
  end

  it 'generates TXT, HTML, and PDF reports and index.html for sample_data/minimal' do
    Dir.mktmpdir do |output_dir|
      opts = run_options_for(output_dir)
      book_set = RockBooks::BookSetLoader.load(opts)
      suppress_output do
        reporter = described_class.new(book_set, run_options: opts, formats: %w[html pdf txt])
        reporter.generate
      end

      %w[balance_sheet income_statement chart_of_accounts receipts all_txns_by_date
        all_txns_by_amount all_txns_by_acct].each do |name|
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
      expect(index_html).to include('href="chart_of_accounts.html"')
      # The index page is self-contained, so it works offline: no scripts, external stylesheets,
      # frames, plugins, or CSS imports. Images are allowed, but only from local paths.
      expect(index_html).not_to match(/<script|<link|<iframe|<object|<embed|@import/i)
      expect(index_html).not_to match(%r{\ssrc\s*=\s*["']?(?:https?:)?//|url\(\s*["']?(?:https?:)?//}i)

      balance_sheet_txt = File.read(File.join(output_dir, 'txt', 'balance_sheet.txt'))
      expect(balance_sheet_txt).to include('Balance Sheet')
      expect(balance_sheet_txt).to include('XYZ Consulting, Inc.')

      chart_txt = File.read(File.join(output_dir, 'txt', 'chart_of_accounts.txt'))
      book_set.chart_of_accounts.accounts.each do |account|
        fields = [account.code, account.type.to_s.capitalize, account.name]
        row = fields.map { |field| Regexp.escape(field) }.join(' +')
        expect(chart_txt).to match(/^#{row}$/)
      end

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
        opts = run_options_for(output_dir)
        book_set = RockBooks::BookSetLoader.load(opts)
        report_time = Time.utc(2019, 1, 1) # as in bin/regenerate-sample-reports
        suppress_output do
          described_class.new(book_set, run_options: opts, report_time: report_time,
            formats: %w[html pdf txt]).generate
        end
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
    run_options = OpenStruct.new(input_dir: sample_input_dir, do_receipts: false)
    context = described_class.new(
      RockBooks::BookSetLoader.load(run_options),
      run_options: run_options
    ).context
    expect(context.report_time).to be_within(5).of(Time.now)
    expect(context.report_time).to equal(context.report_time)
    expect(context.version).to eq(RockBooks::VERSION)
    expect(context.extra_output_line).to eq(RockBooks::DEFAULT_EXTRA_LINE_ENABLED)
  end

  it 'uses a custom version in text, HTML, and PDF reports when version: is passed' do
    Dir.mktmpdir do |output_dir|
      opts = run_options_for(output_dir)
      book_set = RockBooks::BookSetLoader.load(opts)
      reporter = described_class.new(
        book_set, run_options: opts, report_time: Time.utc(2019, 1, 1), version: 'x.y.z',
        formats: %w[html pdf txt]
      )
      expect(reporter.context.version).to eq('x.y.z')
      suppress_output { reporter.generate }

      balance_sheet_txt = File.read(File.join(output_dir, 'txt', 'balance_sheet.txt'))
      expect(balance_sheet_txt).to include('by RockBooks version x.y.z')
      expect(balance_sheet_txt).not_to include(RockBooks::VERSION)

      index_html = File.read(File.join(output_dir, 'html', 'index.html'))
      expect(index_html).to include('RockBooks vx.y.z', 'by RockBooks version x.y.z')
      expect(index_html).not_to include(RockBooks::VERSION)

      balance_sheet_pdf = File.binread(File.join(output_dir, 'pdf', 'balance_sheet.pdf'))
      expected_creator = "RockBooks vx.y.z (#{RockBooks::PROJECT_URL})".encode('UTF-16BE').unpack1('H*')
      expect(balance_sheet_pdf).to match(%r{/RBCreator <feff#{expected_creator}>}i)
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

    book_set = RockBooks::BookSet.new(chart_of_accounts: chart, journals: [journal])
    context = RockBooks::ReportContext.new(book_set)
    data = RockBooks::JournalData.new(journal: journal, context: context).fetch
    report = RockBooks::JournalReport.new(data: data, context: context).generate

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

    book_set = RockBooks::BookSet.new(chart_of_accounts: chart, journals: [journal])
    context = RockBooks::ReportContext.new(book_set)
    data = RockBooks::JournalData.new(journal: journal, context: context).fetch
    report = RockBooks::JournalReport.new(data: data, context: context).generate

    entries_section = report.split('Totals').first
    expect(entries_section).to include('Checking')
    expect(entries_section).to include('Owner Equity')
    expect(entries_section).to include('Initial capital contribution')
    expect(report).not_to include('Amounts shown are s to specified accounts')
  end

  it 'creates a missing output directory, and raises RockBooks::Error if it cannot' do
    Dir.mktmpdir do |dir|
      new_dir = File.join(dir, 'new', 'reports')
      suppress_output { build_reporter(new_dir).generate }
      expect(File.exist?(File.join(new_dir, 'html', 'balance_sheet.html'))).to be true

      expect_failure = ->(output_dir, message) do
        suppress_output do
          reporter = build_reporter(output_dir)
          expect(reporter.progress_bar).to be_nil # created by generate
          expect { reporter.generate }.to raise_error(RockBooks::Error, message)
          # Nothing was drawn, so the bar is left untouched rather than stopped.
          expect(reporter.progress_bar.current).to eq(0)
          expect(reporter.progress_bar).not_to be_stopped
        end
      end

      # The output directory itself is a regular file.
      blocking_file = File.join(dir, 'not_a_dir')
      File.write(blocking_file, 'x')
      expect_failure.(blocking_file, /'#{Regexp.escape(blocking_file)}' is not a directory/)

      # The output directory is a dangling symlink (File.exist? is false for it).
      dangling_link = File.join(dir, 'dangling')
      File.symlink(File.join(dir, 'no_such_target'), dangling_link)
      expect_failure.(dangling_link, /'#{Regexp.escape(dangling_link)}' is not a directory/)

      # A path with a null byte (possible only from a library caller).
      expect_failure.("#{dir}/bad\0name", /could not be checked or created: .*null byte/)
      expect_failure.(123, /could not be checked or created: no implicit conversion/)

      # The output directory exists, but one of its selected format subdirectories is a file.
      partial_dir = File.join(dir, 'partial')
      FileUtils.mkdir_p(partial_dir)
      partial_html = File.join(partial_dir, 'html')
      File.write(partial_html, 'x')
      expect_failure.(partial_dir,
        /tree under '#{Regexp.escape(partial_dir)}' could not be checked or created: .*html/)

      ['', nil, '   ', "\t"].each { |blank| expect_failure.(blank, /No output directory was specified/) }
    end
  end

  describe 'with an existing output tree' do
    it 'leaves the progress bar finished, not stopped, after a successful run' do
      Dir.mktmpdir do |output_dir|
        suppress_output do
          reporter = build_reporter(output_dir)
          reporter.generate
          expect(reporter.progress_bar).to be_complete
          expect(reporter.progress_bar).not_to be_stopped
        end
      end
    end

    # Each case makes one directory unwritable, so that the first write into it fails:
    # html/index.html (written by HtmlFormat#render_before_reports, before any report),
    # the first per-report .txt and .pdf files, and the single-account .html reports
    # (written by HtmlFormat#render_report).
    {
      'html'                => /index\.html/,
      'txt'                 => /[^\/']+\.txt/,
      'pdf'                 => /[^\/']+\.pdf/,
      'html/single-account' => /[^\/']+\.html/,
    }.each do |subdir, file_pattern|
      it "raises RockBooks::Error naming the file when #{subdir} cannot be written to" do
        skip 'root ignores directory permissions' if Process.uid.zero?

        Dir.mktmpdir do |output_dir|
          %w[txt pdf html].each do |format|
            FileUtils.mkdir_p(File.join(output_dir, format, 'single-account'))
          end
          unwritable_dir = File.join(output_dir, subdir)
          File.chmod(0o500, unwritable_dir)
          begin
            expected_message = %r{
              \AReport\ file\ '#{Regexp.escape(unwritable_dir)}/#{file_pattern}'\ could\ not\ be\ written
              .*incomplete.*Permission\ denied
            }x
            suppress_output do
              reporter = build_reporter(output_dir, formats: %w[html pdf txt])
              expect { reporter.generate }.to raise_error(RockBooks::Error, expected_message)
              expect(reporter.progress_bar).to be_stopped
            end
          ensure
            File.chmod(0o700, unwritable_dir)
          end
        end
      end
    end

    it 'does not report a report-page template read error as a write failure' do
      Dir.mktmpdir do |output_dir|
        allow(ErbHelper).to receive(:render_hashes).and_call_original
        allow(ErbHelper).to receive(:render_hashes).with('html/report_page.html.erb', any_args)
          .and_raise(Errno::ENOENT, 'report_page.html.erb')
        suppress_output do
          reporter = build_reporter(output_dir)
          expect { reporter.generate }.to raise_error(Errno::ENOENT, /report_page\.html\.erb/)
        end
        expect(File.exist?(File.join(output_dir, 'html', 'index.html'))).to be true
      end
    end

    it 'does not report a PDF rendering error (e.g. a missing font) as a write failure' do
      Dir.mktmpdir do |output_dir|
        suppress_output do
          reporter = build_reporter(output_dir, formats: %w[html pdf])
          pdf_format = RockBooks::OutputFormats.fetch(:pdf)
          allow(pdf_format).to receive(:render_prawn_document).and_raise(Errno::ENOENT, 'font.ttf')
          expect { reporter.generate }.to raise_error(Errno::ENOENT, /font\.ttf/)
          expect(reporter.progress_bar).to be_stopped

          # The same reporter can generate again, with a fresh progress bar.
          allow(pdf_format).to receive(:render_prawn_document).and_call_original
          reporter.generate
          expect(reporter.progress_bar).to be_complete
        end
      end
    end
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
      book_set = RockBooks::BookSet.new(chart_of_accounts: chart, journals: [journal])
      reporter = nil
      suppress_output do
        reporter = described_class.new(book_set, run_options: run_options, formats: %w[html txt])
        reporter.generate
      end

      expect(reporter.get_all_report_data).not_to have_key(:receipts)
      expect(reporter.get_all_report_data[:chart_of_accounts])
        .to eq(title: '2020 Chart', accounts: chart.accounts)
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
        nil_book_set = RockBooks::BookSet.new(chart_of_accounts: chart, journals: [journal])
        nil_reporter = nil
        suppress_output do
          nil_reporter = described_class.new(nil_book_set, run_options: nil_opts)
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

  describe 'format selection' do
    it 'writes HTML only by default when formats: is omitted or nil' do
      [nil, :omitted].each do |mode|
        Dir.mktmpdir do |output_dir|
          opts = run_options_for(output_dir, do_receipts: false)
          book_set = RockBooks::BookSetLoader.load(opts)
          reporter =
            if mode == :omitted
              described_class.new(book_set, run_options: opts)
            else
              described_class.new(book_set, run_options: opts, formats: nil)
            end
          expect(reporter.format_names).to eq(%i[html])
          suppress_output { reporter.generate }

          expect(File.exist?(File.join(output_dir, 'html', 'index.html'))).to be true
          expect(File.exist?(File.join(output_dir, 'html', 'balance_sheet.html'))).to be true
          expect(File.exist?(File.join(output_dir, 'html', 'single-account', 'acct_ck.hsbc.html'))).to be true
          expect(Dir.exist?(File.join(output_dir, 'pdf'))).to be false
          expect(Dir.exist?(File.join(output_dir, 'txt'))).to be false

          index_html = File.read(File.join(output_dir, 'html', 'index.html'))
          expect(index_html).not_to include('id="other-formats"')
        end
      end
    end

    [
      { formats: %w[html],          heading: nil },
      { formats: %w[pdf],           heading: nil },
      { formats: %w[txt],           heading: nil },
      { formats: %w[html pdf],      heading: 'Reports in PDF Format' },
      { formats: %w[html txt],      heading: 'Reports in Text Format' },
      { formats: %w[pdf txt],       heading: nil },
      { formats: %w[html pdf txt],  heading: 'Reports in PDF and Text Formats' },
    ].each do |entry|
      it "writes only #{entry[:formats].join(', ')} when formats: #{entry[:formats].inspect} is given" do
        selected = entry[:formats]
        unselected = %w[html pdf txt] - selected

        Dir.mktmpdir do |output_dir|
          reporter = build_reporter(output_dir, formats: selected)
          expect(reporter.format_names).to eq(selected.map(&:to_sym))
          suppress_output { reporter.generate }

          selected.each do |fmt|
            balance_sheet = File.join(output_dir, fmt, "balance_sheet.#{fmt}")
            expect(File.exist?(balance_sheet)).to be true
            expect(File.binread(balance_sheet).start_with?('%PDF-')).to be true if fmt == 'pdf'
            single_acct = File.join(output_dir, fmt, 'single-account', "acct_ck.hsbc.#{fmt}")
            expect(File.exist?(single_acct)).to be true
          end

          unselected.each do |fmt|
            expect(Dir.exist?(File.join(output_dir, fmt))).to be false
          end

          index_path = File.join(output_dir, 'html', 'index.html')
          if selected.include?('html')
            expect(File.exist?(index_path)).to be true
            index_html = File.read(index_path)
            if entry[:heading]
              expect(index_html).to include(entry[:heading])
              (selected - ['html']).each { |fmt| expect(index_html).to include("href=\"../#{fmt}\"") }
              unselected.each { |fmt| expect(index_html).not_to include("href=\"../#{fmt}\"") }
            else
              expect(index_html).not_to include('id="other-formats"')
              expect(index_html).not_to include('href="../pdf"')
              expect(index_html).not_to include('href="../txt"')
            end
          else
            expect(File.exist?(index_path)).to be false
          end
        end
      end
    end

    it 'ignores blocked or unwritable directories for unselected formats' do
      skip 'root ignores directory permissions' if Process.uid.zero?

      Dir.mktmpdir do |output_dir|
        File.write(File.join(output_dir, 'pdf'), 'blocking file')
        txt_dir = File.join(output_dir, 'txt')
        FileUtils.mkdir_p(txt_dir)
        File.chmod(0o500, txt_dir)
        begin
          reporter = build_reporter(output_dir, formats: :html)
          suppress_output { expect { reporter.generate }.not_to raise_error }
          expect(File.exist?(File.join(output_dir, 'html', 'index.html'))).to be true
        ensure
          File.chmod(0o700, txt_dir)
        end
      end
    end

    it 'leaves stale output untouched and does not link unselected directories from earlier runs' do
      Dir.mktmpdir do |output_dir|
        suppress_output { build_reporter(output_dir, formats: %w[html pdf txt]).generate }
        pdf_sentinel = File.join(output_dir, 'pdf', 'balance_sheet.pdf')
        txt_sentinel = File.join(output_dir, 'txt', 'balance_sheet.txt')
        expect(File.exist?(pdf_sentinel)).to be true
        expect(File.exist?(txt_sentinel)).to be true

        suppress_output { build_reporter(output_dir, formats: :html).generate }
        expect(File.exist?(pdf_sentinel)).to be true
        expect(File.exist?(txt_sentinel)).to be true
        index_html = File.read(File.join(output_dir, 'html', 'index.html'))
        expect(index_html).not_to include('id="other-formats"')
        expect(index_html).not_to include('href="../pdf"')
        expect(index_html).not_to include('href="../txt"')

        File.write(File.join(output_dir, 'html', 'index.html'), 'previous index')
        suppress_output { build_reporter(output_dir, formats: :pdf).generate }
        expect(File.read(File.join(output_dir, 'html', 'index.html'))).to eq('previous index')
      end
    end

    it 'validates formats in initialize before creating any directories' do
      Dir.mktmpdir do |dir|
        out_dir = File.join(dir, 'never_created')
        opts = run_options_for(out_dir, do_receipts: false)
        book_set = RockBooks::BookSetLoader.load(opts)

        [:bogus, [], '', '   ', :clear, %w[clear pdf], [:pdf, nil], [[:pdf]], 123].each do |bad|
          expect { described_class.new(book_set, run_options: opts, formats: bad) }
            .to raise_error(RockBooks::FormatError)
        end
        expect(Dir.exist?(out_dir)).to be false
      end
    end

    it 'supports BookSetReporter.all_reports without passing formats or creating directories' do
      Dir.mktmpdir do |dir|
        out_dir = File.join(dir, 'never_created')
        opts = run_options_for(out_dir, do_receipts: false)
        book_set = RockBooks::BookSetLoader.load(opts)
        expect(described_class.all_reports(book_set, run_options: opts))
          .to include(:bs_is, :chart_of_accounts, :journals)
        expect(Dir.exist?(out_dir)).to be false
      end
    end

    it 'derives progress bar totals and stops the bar on first-report failure without HTML' do
      skip 'root ignores directory permissions' if Process.uid.zero?

      Dir.mktmpdir do |output_dir|
        html_reporter = build_reporter(output_dir, formats: :html)
        suppress_output { html_reporter.generate }
        expect(html_reporter.progress_bar.total).to eq(html_reporter.report_count + 2)
        expect(html_reporter.progress_bar).to be_complete

        txt_reporter = build_reporter(output_dir, formats: :txt)
        suppress_output { txt_reporter.generate }
        expect(txt_reporter.progress_bar.total).to eq(txt_reporter.report_count + 1)
        expect(txt_reporter.progress_bar).to be_complete
      end

      Dir.mktmpdir do |output_dir|
        txt_dir = File.join(output_dir, 'txt')
        FileUtils.mkdir_p(File.join(txt_dir, 'single-account'))
        File.chmod(0o500, txt_dir)
        begin
          failing_reporter = build_reporter(output_dir, formats: :txt)
          suppress_output do
            expect { failing_reporter.generate }.to raise_error(RockBooks::Error, /balance_sheet\.txt/)
            expect(failing_reporter.progress_bar).to be_stopped
          end
        ensure
          File.chmod(0o700, txt_dir)
        end
      end
    end

    it 'generates json/reports.json and yaml/reports.yaml without creating per-report subdirs' do
      require 'json'
      require 'yaml'

      Dir.mktmpdir do |output_dir|
        opts = run_options_for(output_dir, do_receipts: true)
        book_set = RockBooks::BookSetLoader.load(opts)
        fixed_time = Time.new(2019, 1, 1, 12, 0, 0, '-05:00')
        reporter = described_class.new(
          book_set, run_options: opts, report_time: fixed_time, version: 'x.y.z',
          formats: %w[json yaml]
        )
        suppress_output { reporter.generate }

        expect(reporter.progress_bar.total).to eq(3)
        expect(reporter.progress_bar).to be_complete
        expect(Dir.exist?(File.join(output_dir, 'html'))).to be false
        expect(Dir.exist?(File.join(output_dir, 'pdf'))).to be false
        expect(Dir.exist?(File.join(output_dir, 'txt'))).to be false
        expect(Dir.exist?(File.join(output_dir, 'json', 'single-account'))).to be false
        expect(Dir.exist?(File.join(output_dir, 'yaml', 'single-account'))).to be false

        json_path = File.join(output_dir, 'json', 'reports.json')
        yaml_path = File.join(output_dir, 'yaml', 'reports.yaml')
        expect(File.exist?(json_path)).to be true
        expect(File.exist?(yaml_path)).to be true

        parsed_json = JSON.parse(File.read(json_path))
        parsed_yaml = YAML.safe_load_file(yaml_path)
        expect(parsed_yaml).to eq(parsed_json)
        expect(parsed_json['content']).to eq('results')
        expect(parsed_json['results']['generated_at']).to eq('2019-01-01T17:00:00Z')
        expect(parsed_json['results']['rockbooks_version']).to eq('x.y.z')
        expect(parsed_json['results']['receipts']['existing'].size).to eq(1)
      end

      Dir.mktmpdir do |output_dir|
        opts = run_options_for(output_dir, do_receipts: false)
        book_set = RockBooks::BookSetLoader.load(opts)
        reporter = described_class.new(
          book_set, run_options: opts, report_time: Time.utc(2019, 1, 1), formats: %w[html json yaml]
        )
        suppress_output { reporter.generate }

        index_html = File.read(File.join(output_dir, 'html', 'index.html'))
        expect(index_html).to include('Reports in JSON and YAML Formats')
        expect(index_html).to include('href="../json/reports.json"')
        expect(index_html).to include('href="../yaml/reports.yaml"')

        parsed = JSON.parse(File.read(File.join(output_dir, 'json', 'reports.json')))
        expect(parsed['results']).not_to have_key('receipts')
      end

      unless Process.uid.zero?
        Dir.mktmpdir do |output_dir|
          json_dir = File.join(output_dir, 'json')
          FileUtils.mkdir_p(json_dir)
          File.chmod(0o500, json_dir)
          begin
            failing = build_reporter(output_dir, formats: :json)
            suppress_output do
              expect { failing.generate }.to raise_error(RockBooks::Error, /reports\.json/)
              expect(failing.progress_bar).to be_stopped
            end
          ensure
            File.chmod(0o700, json_dir)
          end
        end
      end
    end

    it 'refuses to overwrite the -i input file (directly, via Pathname, symlink, or hardlink)' do
      require 'pathname'
      sample_book_set = RockBooks::BookSetLoader.load(sample_input_dir)

      Dir.mktmpdir do |dir|
        output_dir = File.join(dir, 'out')
        json_dir = File.join(output_dir, 'json')
        yaml_dir = File.join(output_dir, 'yaml')
        FileUtils.mkdir_p(json_dir)
        FileUtils.mkdir_p(yaml_dir)
        input_json = File.join(json_dir, 'reports.json')
        original = sample_book_set.to_json(content: 'documents')
        File.write(input_json, original)

        build_opts = ->(input_path, out_path) do
          OpenStruct.new(
            input_dir:         input_path,
            output_dir:        out_path,
            receipt_dir:       sample_receipt_dir,
            extra_output_line: true,
            do_receipts:       false
          )
        end

        # Direct path (checked before html/ is created).
        reporter = described_class.new(sample_book_set,
          run_options: build_opts.(input_json, output_dir), formats: %w[html json])
        suppress_output do
          expect { reporter.generate }
            .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)
        end
        expect(File.read(input_json)).to eq(original)
        expect(Dir.exist?(File.join(output_dir, 'html'))).to be false

        # Pathname input_dir.
        pathname_reporter = described_class.new(sample_book_set,
          run_options: build_opts.(Pathname.new(input_json), output_dir), formats: :json)
        suppress_output do
          expect { pathname_reporter.generate }
            .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)
        end
        expect(File.read(input_json)).to eq(original)

        # Symlinked output directory.
        link_out = File.join(dir, 'out-link')
        File.symlink(output_dir, link_out)
        link_reporter = described_class.new(sample_book_set,
          run_options: build_opts.(input_json, link_out), formats: :json)
        suppress_output do
          expect { link_reporter.generate }
            .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)
        end
        expect(File.read(input_json)).to eq(original)

        # Hardlink at yaml/reports.yaml pointing to a separate input YAML file.
        input_yaml = File.join(dir, 'source.yaml')
        original_yaml = sample_book_set.to_yaml(content: 'documents')
        File.write(input_yaml, original_yaml)
        File.link(input_yaml, File.join(yaml_dir, 'reports.yaml'))
        hardlink_reporter = described_class.new(sample_book_set,
          run_options: build_opts.(input_yaml, output_dir), formats: :yaml)
        suppress_output do
          expect { hardlink_reporter.generate }
            .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)
        end
        expect(File.read(input_yaml)).to eq(original_yaml)
      end
    end
  end
end
