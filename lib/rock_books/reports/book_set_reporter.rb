# frozen_string_literal: true

require 'fileutils'
require 'forwardable'
require_relative '../constants'
require_relative '../errors/error'
require_relative '../version'

require_relative 'balance_sheet'
require_relative 'chart_of_accounts_report'
require_relative 'data/bs_is_data'
require_relative 'data/journal_data'
require_relative 'data/multidoc_txn_by_account_data'
require_relative 'data/multidoc_txn_report_data'
require_relative 'data/receipts_report_data'
require_relative 'data/tx_one_account_data'
require_relative 'income_statement'
require_relative 'journal_report'
require_relative 'multidoc_txn_by_account_report'
require_relative 'multidoc_txn_report'
require_relative 'output_formats'
require_relative 'receipts_report'
require_relative 'report_context'
require_relative 'report_document'
require_relative 'report_run'
require_relative 'tx_one_account'

require 'tty-progressbar'

module RockBooks
  class BookSetReporter
    extend Forwardable

    attr_reader :book_set, :run_options, :context, :formats, :output_dir, :progress_bar

    def_delegator :book_set, :all_entries
    def_delegator :book_set, :journals
    def_delegator :book_set, :chart_of_accounts

    def self.all_reports(book_set, run_options:, report_time: Time.now, version: VERSION)
      new(book_set, run_options: run_options, report_time: report_time, version: version).get_all_report_data
    end

    def self.generate(book_set, run_options:, report_time: Time.now, version: VERSION, formats: nil)
      new(book_set, run_options: run_options, report_time: report_time, version: version,
        formats: formats).generate
    end

    def initialize(book_set, run_options:, report_time: Time.now, version: VERSION, formats: nil)
      @book_set = book_set
      @run_options = run_options
      @output_dir = run_options.output_dir
      extra_line = run_options.respond_to?(:extra_output_line) ? run_options.extra_output_line : nil
      @context = ReportContext.new(
        book_set,
        extra_output_line: extra_line.nil? ? DEFAULT_EXTRA_LINE_ENABLED : extra_line,
        report_time:       report_time,
        version:           version
      )
      @formats = (formats.nil? ? OutputFormats.resolve_default : OutputFormats.resolve(formats)).freeze
    end

    def receipts_enabled?
      RockBooks.receipts_enabled?(run_options)
    end

    def format_names
      formats.map(&:name)
    end

    # progress_bar is nil until generate is first called.
    def generate
      run = ReportRun.new(
        book_set:    book_set,
        run_options: run_options,
        context:     context,
        output_dir:  output_dir,
        formats:     formats
      )
      # A new bar for each run, so that generate can be called again after a failure
      # (a stopped bar draws nothing more).
      @progress_bar = TTY::ProgressBar.new('[:bar] :caption', total: total_steps)
      begin
        create_directories
        run_before_reports(run)
        generate_per_report_files(run) if per_report_formats.any?
        run_after_reports(run)
        progress_bar.advance(caption: 'Finished generating reports.')
        progress_bar.finish
      ensure
        # On failure, end the bar's line so the error message starts on its own line.
        # stop is skipped after a successful finish (it would still mark the bar
        # stopped and emit a :stopped event) and when the bar was never advanced, e.g.
        # when create_directories fails (on a terminal it would draw an empty bar).
        progress_bar.stop unless progress_bar.done? || progress_bar.current.zero?
      end
    end

    def report_count
      bal_sheet_income_statement = 2
      chart_of_accounts_count = 1
      journal_count = journals.size
      txn_report_count = 3
      single_account_count = chart_of_accounts.accounts.size
      receipt_report_count = receipts_enabled? ? 1 : 0
      bal_sheet_income_statement + chart_of_accounts_count + journal_count +
        txn_report_count + single_account_count + receipt_report_count
    end

    def get_all_report_data # rubocop:disable Naming/AccessorMethodName
      reports = {}

      reports[:bs_is] = BsIsData.new(context)
      reports[:chart_of_accounts] = chart_of_accounts_data

      reports[:journals] = journals.to_h do |journal|
        [journal.short_name, JournalData.new(journal: journal, context: context).fetch]
      end

      reports[:txn_reports] = {
        by_account: MultidocTxnByAccountData.new(context).fetch,
        by_date:    MultidocTxnReportData.new(context: context, sort_by: :date).fetch,
        by_amount:  MultidocTxnReportData.new(context: context, sort_by: :amount).fetch,
      }

      reports[:single_accounts] = chart_of_accounts.accounts.to_h do |account|
        [account.code.to_sym, TxOneAccountData.new(context: context, account_code: account.code).fetch]
      end

      if receipts_enabled?
        reports[:receipts] = ReceiptsReportData.new(
          all_entries: book_set.all_entries, receipt_dir: run_options.receipt_dir
        ).fetch
      end
      reports
    end

    # All methods after this point are private.

    private def per_report_formats
      @per_report_formats ||= formats.select(&:per_report?)
    end

    private def total_steps
      before_steps = formats.count(&:writes_before_reports?)
      report_steps = per_report_formats.any? ? report_count : 0
      after_steps = formats.count(&:writes_after_reports?)
      before_steps + report_steps + after_steps + 1
    end

    private def run_before_reports(run)
      formats.select(&:writes_before_reports?).each do |fmt|
        progress_bar.advance(caption: fmt.before_reports_caption)
        write_output_file(fmt.render_before_reports(run))
      end
    end

    private def run_after_reports(run)
      formats.select(&:writes_after_reports?).each do |fmt|
        progress_bar.advance(caption: fmt.after_reports_caption)
        write_output_file(fmt.render_after_reports(run))
      end
    end

    private def generate_per_report_files(run)
      do_statements(run)
      do_chart_of_accounts_report(run)
      do_journals(run)
      do_transaction_reports(run)
      do_single_account_reports(run)
      do_receipts_report(run) if receipts_enabled?
    end

    private def build_document(run, short_name, data, report_class, single_account: false)
      ReportDocument.new(
        short_name:     short_name,
        data:           data,
        metadata:       run.report_metadata(short_name),
        single_account: single_account
      ) { report_class.new(data: data, context: context).generate }
    end

    private def do_statements(run)
      bs_is_data = run.bs_is_data

      bal_sheet = build_document(run, :balance_sheet, bs_is_data.bal_sheet_data, BalanceSheet)
      write_report(bal_sheet, run)

      inc_stat = build_document(run, :income_statement, bs_is_data.inc_stat_data, IncomeStatement)
      write_report(inc_stat, run)
    end

    private def chart_of_accounts_data
      { title: chart_of_accounts.title, accounts: chart_of_accounts.accounts }
    end

    private def do_chart_of_accounts_report(run)
      report = build_document(run, :chart_of_accounts, chart_of_accounts_data, ChartOfAccountsReport)
      write_report(report, run)
    end

    private def do_journals(run)
      journals.each do |journal|
        report_data = JournalData.new(journal: journal, context: context).fetch
        report = build_document(run, journal.short_name, report_data, JournalReport)
        write_report(report, run)
      end
    end

    private def do_transaction_reports(run)
      do_date_or_amount_report = ->(sort_field, short_name) do
        data = MultidocTxnReportData.new(context: context, sort_by: sort_field).fetch
        report = build_document(run, short_name, data, MultidocTransactionReport)
        write_report(report, run)
      end

      do_date_or_amount_report.(:date,   :all_txns_by_date)
      do_date_or_amount_report.(:amount, :all_txns_by_amount)

      by_acct_data = MultidocTxnByAccountData.new(context).fetch
      by_acct_report = build_document(
        run, :all_txns_by_acct, by_acct_data, MultidocTransactionByAccountReport
      )
      write_report(by_acct_report, run)
    end

    private def do_single_account_reports(run)
      chart_of_accounts.accounts.each do |account|
        short_name = ('acct_' + account.code).to_sym
        data = TxOneAccountData.new(context: context, account_code: account.code).fetch
        report = build_document(run, short_name, data, TxOneAccount, single_account: true)
        write_report(report, run)
      end
    end

    private def do_receipts_report(run)
      report = build_document(run, :receipts, run.receipts_data, ReceiptsReport)
      write_report(report, run)
    end

    # The output directory is created here, when reports are about to be written,
    # rather than during option validation, so that read-only commands
    # (queries, the shell) do not create it.
    private def create_directories
      # .b: strip would raise ArgumentError on a string with invalid UTF-8 bytes.
      if output_dir.to_s.b.strip.empty?
        # File.join('', 'txt') is '/txt', so a blank output_dir would write to the root.
        raise Error, 'No output directory was specified.'
      end

      # File.exist? follows symlinks, so check for a dangling symlink separately.
      if (File.exist?(output_dir) || File.symlink?(output_dir)) && !File.directory?(output_dir)
        raise Error, "Output directory '#{output_dir}' is not a directory " \
          '(it is a file, or a symlink to something other than a directory).'
      end

      guard_fixed_output_paths

      FileUtils.mkdir_p(output_dir)
      formats.each do |fmt|
        next unless fmt.subdir

        target = if fmt.per_report?
          File.join(output_dir, fmt.subdir, SINGLE_ACCT_SUBDIR)
        else
          File.join(output_dir, fmt.subdir)
        end
        FileUtils.mkdir_p(target)
      end
    rescue SystemCallError, ArgumentError, TypeError => e
      # mkdir_p may fail on output_dir itself (e.g. its parent is unwritable) or on
      # any directory below it; e.message names the one that failed. ArgumentError
      # and TypeError cover an invalid output_dir from a library caller (e.g. one
      # with a null byte, or not a string), which fails when it is first inspected.
      raise Error, "Report directory tree under '#{output_dir}' could not be checked or created: #{e.message}"
    end

    private def input_file_path
      return @input_file_path if defined?(@input_file_path)

      input_path = run_options.respond_to?(:input_dir) ? run_options.input_dir : nil
      input_path = input_path.to_path if input_path.respond_to?(:to_path)
      @input_file_path = if input_path.is_a?(String) &&
          !input_path.include?("\0") && File.file?(input_path)
        input_path
      end
    end

    private def guard_fixed_output_paths
      formats.each do |fmt|
        path = fmt.fixed_output_path(output_dir)
        guard_not_overwriting_input_file(path) if path
      end
    end

    private def guard_not_overwriting_input_file(target_path)
      input_path = input_file_path
      return unless input_path
      return unless RockBooks.same_file_target?(target_path, input_path)

      raise Error, "Refusing to overwrite input file '#{run_options.input_dir}'."
    end

    # Writes content (already rendered) to filespec, converting a write failure
    # (e.g. an unwritable output tree or a full disk) into a RockBooks::Error.
    # Taking the rendered OutputFile keeps rendering, which can fail for other
    # reasons (such as a missing template or font), out of the rescue.
    private def write_output_file(output_file)
      guard_not_overwriting_input_file(output_file.path)
      if output_file.binary
        File.binwrite(output_file.path, output_file.content)
      else
        File.write(output_file.path, output_file.content)
      end
    rescue SystemCallError => e
      raise Error, "Report file '#{output_file.path}' could not be written " \
        "(reports from this run may be incomplete): #{e.message}"
    end

    private def write_report(report, run)
      progress_bar.advance(caption: "Generating report: #{report.short_name}")
      per_report_formats.each do |fmt|
        write_output_file(fmt.render_report(report, run))
      end
    end
  end
end
