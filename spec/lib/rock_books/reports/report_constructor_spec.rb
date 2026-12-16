# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/reports/balance_sheet'
require_relative '../../../../lib/rock_books/reports/chart_of_accounts_report'
require_relative '../../../../lib/rock_books/reports/income_statement'
require_relative '../../../../lib/rock_books/reports/journal_report'
require_relative '../../../../lib/rock_books/reports/multidoc_txn_report'
require_relative '../../../../lib/rock_books/reports/multidoc_txn_by_account_report'
require_relative '../../../../lib/rock_books/reports/receipts_report'
require_relative '../../../../lib/rock_books/reports/tx_one_account'
require_relative '../../../../lib/rock_books/reports/index_html_page'
require_relative '../../../../lib/rock_books/reports/data/journal_data'
require_relative '../../../../lib/rock_books/reports/data/multidoc_txn_report_data'
require_relative '../../../../lib/rock_books/reports/data/tx_one_account_data'
require_relative '../../../../lib/rock_books/reports/data/receipts_report_data'
require_relative '../../../../lib/rock_books/reports/data/bs_is_section_data'

# The text report classes, the index page, and the report data classes that
# take more than one argument take their arguments as keywords, so a positional
# call, or one that leaves out a keyword, fails at once. (BsIsData and
# MultidocTxnByAccountData take only a context, and stay positional.)
RSpec.describe 'report constructors' do
  report_classes = [
    RockBooks::BalanceSheet,
    RockBooks::ChartOfAccountsReport,
    RockBooks::IncomeStatement,
    RockBooks::JournalReport,
    RockBooks::MultidocTransactionReport,
    RockBooks::MultidocTransactionByAccountReport,
    RockBooks::ReceiptsReport,
    RockBooks::TxOneAccount,
  ]

  # The constructors only store their arguments, so stand-ins suffice.
  let(:data) { {} }
  let(:context) { Object.new }

  report_classes.each do |report_class|
    describe report_class do
      it 'takes data: and context: keywords and exposes them as data and context' do
        report = report_class.new(data: data, context: context)

        expect(report.data).to equal(data)
        expect(report.context).to equal(context)
      end
    end
  end

  # Every keyword constructor, by its keywords. Some constructors use their
  # arguments, so these examples only check calls that Ruby rejects before the
  # constructor body runs.
  report_classes.to_h { |report_class| [report_class, %i[data context]] }.merge(
    RockBooks::JournalData           => %i[journal context],
    RockBooks::MultidocTxnReportData => %i[context sort_by],
    RockBooks::TxOneAccountData      => %i[context account_code],
    RockBooks::ReceiptsReportData    => %i[all_entries receipt_dir],
    RockBooks::IndexHtmlPage         => %i[context metadata run_options],
    RockBooks::BsIsSectionData       => %i[type context journals_acct_totals]
  ).each do |klass, keywords|
    describe klass do
      let(:args) { keywords.map { Object.new } }

      it 'rejects positional arguments in either order' do
        expect { klass.new(*args) }.to raise_error(ArgumentError)
        expect { klass.new(*args.reverse) }.to raise_error(ArgumentError)
      end

      it "requires each of its keywords (#{keywords.join(', ')})" do
        keywords.each do |omitted|
          kwargs = keywords.zip(args).to_h.except(omitted)
          expect { klass.new(**kwargs) }.to raise_error(ArgumentError, /missing keyword: :#{omitted}/)
        end
      end
    end
  end

  describe RockBooks::IndexHtmlPage do
    it 'accepts an optional formats: keyword defaulting to no other formats' do
      fake_context = Struct.new(:journals, :chart_of_accounts).new([], nil)
      page = described_class.new(context: fake_context, metadata: '', run_options: nil)
      expect(page.data[:other_formats]).to eq([])

      page_with_formats = described_class.new(
        context: fake_context, metadata: '', run_options: nil, formats: [:pdf]
      )
      expect(page_with_formats.data[:other_formats]).to eq([{ href: '../pdf', label: 'PDF Format' }])
    end
  end
end
