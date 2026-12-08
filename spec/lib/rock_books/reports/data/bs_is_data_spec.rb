# frozen_string_literal: true

require 'spec_helper'
require 'ostruct'
require_relative '../../../../../lib/rock_books/documents/book_set'
require_relative '../../../../../lib/rock_books/reports/data/bs_is_data'
require_relative '../../../../../lib/rock_books/reports/report_context'

RSpec.describe RockBooks::BsIsData do
  subject(:bs_is) { described_class.new(context) }

  let(:chart) do
    RockBooks::ChartOfAccounts.from_string(<<~CHART)
      @doc_type: chart_of_accounts
      @title: 2020 Chart
      @entity: Test Corp
      @start_date: 2020-01-01
      @end_date: 2020-12-31

      ck      A  Checking
      loan    L  Bank Loan
      equity  O  Owner Equity
      sales   I  Consulting Revenue
      rent    E  Office Rent
    CHART
  end

  let(:general_journal) do
    RockBooks::Journal.from_string(chart, <<~JOURNAL)
      @doc_type: general_journal
      @title: General Journal
      @short_name: general

      2020-01-01  ck 1000.00  equity -1000.00
      2020-02-01  ck 500.00   sales  -500.00
      2020-03-01  ck 200.00   loan   -200.00
    JOURNAL
  end

  let(:checking_journal) do
    RockBooks::Journal.from_string(chart, <<~JOURNAL)
      @doc_type: journal
      @title: Checking Disbursements
      @short_name: ck.disb
      @account_code: ck

      2020-04-01  150.00  rent
    JOURNAL
  end

  let(:book_set) do
    opts = OpenStruct.new(extra_output_line: true)
    RockBooks::BookSet.new(opts, chart, [general_journal, checking_journal])
  end

  let(:context) { RockBooks::ReportContext.new(book_set) }


  describe '#bal_sheet_data' do
    it 'computes asset, liability, and equity section totals with sign reversal and grand total' do
      data = bs_is.bal_sheet_data

      expect(data[:entity]).to eq('Test Corp')
      expect(data[:end_date]).to eq(Date.iso8601('2020-12-31'))
      expect(data[:sections][:asset][:total]).to eq(1550.0)
      expect(data[:sections][:liability][:total]).to eq(200.0)
      expect(data[:sections][:equity][:total]).to eq(1000.0)
      # Assets (1550) - Liabilities (200) - Equity (1000) == Net Income (350)
      expect(data[:grand_total]).to eq(350.0)
      totals = %i[asset liability equity].map { |type| data[:sections][type][:total] } + [data[:grand_total]]
      expect(totals).to all(be_a(BigDecimal))
    end
  end

  describe '#inc_stat_data' do
    it 'computes income, expense, and net income' do
      data = bs_is.inc_stat_data

      expect(data[:start_date]).to eq(Date.iso8601('2020-01-01'))
      expect(data[:end_date]).to eq(Date.iso8601('2020-12-31'))
      expect(data[:sections][:income][:total]).to eq(500.0)
      expect(data[:sections][:expense][:total]).to eq(150.0)
      expect(data[:net_income]).to eq(350.0)
      totals = %i[income expense].map { |type| data[:sections][type][:total] } + [data[:net_income]]
      expect(totals).to all(be_a(BigDecimal))
    end
  end
end
