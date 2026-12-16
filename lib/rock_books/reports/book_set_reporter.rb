# frozen_string_literal: true

require 'amazing_print'
require 'fileutils'
require_relative '../constants'
require_relative '../errors/error'
require_relative '../version'

require_relative 'balance_sheet'
require_relative 'chart_of_accounts_report'
require_relative 'data/bs_is_data'
require_relative 'data/receipts_report_data'
require_relative 'income_statement'
require_relative 'index_html_page'
require_relative 'multidoc_txn_report'
require_relative 'receipts_report'
require_relative 'report_context'
require_relative 'journal_report'
require_relative 'multidoc_txn_by_account_report'
require_relative 'tx_one_account'
require_relative 'helpers/erb_helper'
require_relative 'helpers/text_report_helper'
require_relative 'helpers/receipts_hyperlink_converter'

require 'prawn'
require 'tty-progressbar'

module RockBooks
  class BookSetReporter
    extend Forwardable

    attr_reader :book_set, :context, :output_dir, :progress_bar

    def_delegator :book_set, :all_entries
    def_delegator :book_set, :journals
    def_delegator :book_set, :chart_of_accounts
    def_delegator :book_set, :run_options
    def_delegator :book_set, :receipts_enabled?

    FONT_FILESPEC = File.absolute_path(File.join(File.dirname(__FILE__), '..', '..', '..', 'assets', 'fonts',
      'JetBrainsMono-Medium.ttf'))


    def initialize(book_set, report_time: Time.now, version: VERSION)
      @book_set = book_set
      @output_dir = run_options.output_dir
      @context = ReportContext.new(book_set, report_time: report_time, version: version)
    end

    # progress_bar is nil until generate is first called.
    def generate
      # A new bar for each run, so that generate can be called again after a failure
      # (a stopped bar draws nothing more).
      @progress_bar = TTY::ProgressBar.new('[:bar] :caption', total: report_count + 2)
      begin
        create_directories
        create_index_html

        do_statements
        do_chart_of_accounts_report
        do_journals
        do_transaction_reports
        do_single_account_reports
        do_receipts_report if receipts_enabled?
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

    private def do_statements
      bs_is_data = BsIsData.new(context)

      bal_sheet_text_report = BalanceSheet.new(data: bs_is_data.bal_sheet_data, context: context).generate
      write_report(:balance_sheet, bal_sheet_text_report)

      inc_stat_text_report = IncomeStatement.new(data: bs_is_data.inc_stat_data, context: context).generate
      write_report(:income_statement, inc_stat_text_report)
    end


    private def chart_of_accounts_data
      { title: chart_of_accounts.title, accounts: chart_of_accounts.accounts }
    end


    private def do_chart_of_accounts_report
      text_report = ChartOfAccountsReport.new(data: chart_of_accounts_data, context: context).generate
      write_report(:chart_of_accounts, text_report)
    end


    private def do_journals
      journals.each do |journal|
        report_data = JournalData.new(journal: journal, context: context).fetch
        text_report = JournalReport.new(data: report_data, context: context).generate
        write_report(journal.short_name, text_report)
      end
    end


    private def do_transaction_reports
      do_date_or_amount_report = ->(sort_field, short_name) do
        data = MultidocTxnReportData.new(context: context, sort_by: sort_field).fetch
        text_report = MultidocTransactionReport.new(data: data, context: context).generate
        write_report(short_name, text_report)
      end

      do_acct_report = -> do
        data = MultidocTxnByAccountData.new(context).fetch
        text_report = MultidocTransactionByAccountReport.new(data: data, context: context).generate
        write_report(:all_txns_by_acct, text_report)
      end

      do_date_or_amount_report.(:date,   :all_txns_by_date)
      do_date_or_amount_report.(:amount, :all_txns_by_amount)
      do_acct_report.()
    end


    private def do_single_account_reports
      chart_of_accounts.accounts.each do |account|
        short_name = ('acct_' + account.code).to_sym
        data = TxOneAccountData.new(context: context, account_code: account.code).fetch
        text_report = TxOneAccount.new(data: data, context: context).generate
        write_report(short_name, text_report, single_account: true)
      end
    end


    private def do_receipts_report
      data = ReceiptsReportData.new(
        all_entries: book_set.all_entries, receipt_dir: run_options.receipt_dir
      ).fetch
      text_report = ReceiptsReport.new(data: data, context: context).generate
      write_report(:receipts, text_report)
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

      %w[txt pdf html].each do |format|
        FileUtils.mkdir_p(File.join(output_dir, format, SINGLE_ACCT_SUBDIR))
      end
    rescue SystemCallError, ArgumentError, TypeError => e
      # mkdir_p may fail on output_dir itself (e.g. its parent is unwritable) or on
      # any directory below it; e.message names the one that failed. ArgumentError
      # and TypeError cover an invalid output_dir from a library caller (e.g. one
      # with a null byte, or not a string), which fails when it is first inspected.
      raise Error, "Report directory tree under '#{output_dir}' could not be checked or created: #{e.message}"
    end


    # Writes content (already rendered) to filespec, converting a write failure
    # (e.g. an unwritable output tree or a full disk) into a RockBooks::Error.
    # Taking the content rather than a block keeps rendering, which can fail for
    # other reasons (such as a missing template or font), out of the rescue.
    private def write_output_file(filespec, content, binary: false)
      binary ? File.binwrite(filespec, content) : File.write(filespec, content)
    rescue SystemCallError => e
      raise Error, "Report file '#{filespec}' could not be written " \
        "(reports from this run may be incomplete): #{e.message}"
    end


    # "./pdf/short_name.pdf" or "./pdf/single-account/short_name.pdf"
    private def build_filespec(directory, short_name, file_format, single_account: false)
      fragments = [directory, file_format, "#{short_name}.#{file_format}"]
      if single_account
        fragments.insert(2, SINGLE_ACCT_SUBDIR)
      end
      File.join(*fragments)
    end


    private def report_metadata(doc_short_name)
      {
        RBCreator:      "RockBooks v#{context.version} (#{PROJECT_URL})",
        RBEntity:       context.entity,
        RBCreated:      context.report_time.to_s,
        RBDocumentCode: doc_short_name.to_s,
      }
    end


    # Renders the PDF in memory (as Prawn::Document.generate would) so that writing
    # it can be separated from rendering it.
    private def prawn_render_document(report_text, doc_short_name)
      Prawn::Document.new(info: report_metadata(doc_short_name)) do
        font(FONT_FILESPEC, size: 10)
        unicode_nonbreaking_space = "\u00A0"
        text(report_text.gsub(' ', unicode_nonbreaking_space))
      end.render
    end


    private def html_metadata_comment(doc_short_name)
      "\n" + report_metadata(doc_short_name).ai(colors: :none) + "\n"
    end


    private def write_report(short_name, text_report, single_account: false)
      txt_filespec = build_filespec(output_dir, short_name, 'txt', single_account: single_account)
      html_filespec = build_filespec(output_dir, short_name, 'html', single_account: single_account)
      pdf_filespec = build_filespec(output_dir, short_name, 'pdf', single_account: single_account)

      create_text_report = -> { write_output_file(txt_filespec, text_report) }

      create_pdf_report = -> do
        pdf = prawn_render_document(text_report, short_name)
        write_output_file(pdf_filespec, pdf, binary: true)
      end

      create_html_report = -> do
        data = {
          report_body:      text_report,
          title:            "#{short_name} Report -- RockBooks",
          metadata_comment: html_metadata_comment(short_name),
        }
        html_raw_report = ErbHelper.render_hashes('html/report_page.html.erb', data, {})
        html_report = ReceiptsHyperlinkConverter.convert(html_raw_report, html_filespec,
          single_account: single_account)
        write_output_file(html_filespec, html_report)
      end

      create_text_report.()
      create_pdf_report.()
      create_html_report.()

      progress_bar.advance(caption: "Generating report: #{short_name}")
    end


    private def create_index_html
      progress_bar.advance(caption: 'Generating index.html')
      filespec = build_filespec(output_dir, 'index', 'html')
      content = IndexHtmlPage.new(
        context: context, metadata: html_metadata_comment('index.html'), run_options: run_options
      ).generate
      write_output_file(filespec, content)
    end
  end
end
