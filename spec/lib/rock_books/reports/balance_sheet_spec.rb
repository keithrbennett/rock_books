# frozen_string_literal: true

require 'spec_helper'
require 'ostruct'
require_relative '../../../../lib/rock_books/documents/book_set'
require_relative '../../../../lib/rock_books/reports/balance_sheet'
require_relative '../../../../lib/rock_books/reports/report_context'

RSpec.describe RockBooks::BalanceSheet do
  let(:chart) do
    RockBooks::ChartOfAccounts.from_string(<<~CHART)
      @doc_type: chart_of_accounts
      @title: 2020 Chart
      @entity: Test Corp
      @start_date: 2020-01-01
      @end_date: 2020-12-31

      ck      A  Checking
      equity  O  Owner Equity
    CHART
  end

  let(:context) do
    book_set = RockBooks::BookSet.new(OpenStruct.new(extra_output_line: true), chart, [])
    RockBooks::ReportContext.new(book_set)
  end

  def section(extra = {})
    { acct_totals: {}, total: BigDecimal('0') }.merge(extra)
  end

  def data(equity_section)
    {
      end_date:    chart.end_date,
      entity:      'Test Corp',
      grand_total: BigDecimal('0'),
      sections:    { asset: section, liability: section, equity: equity_section },
    }
  end

  [
    ['the current period retained earnings key is missing', {}],
    ['the current period retained earnings amount is nil', { current_period_retained_earnings: nil }],
  ].each do |description, equity_extra|
    it "renders without the current period retained earnings line when #{description}" do
      text = described_class.new(data: data(section(equity_extra)), context: context).generate

      expect(text).to include('Equity')
      expect(text).not_to include(described_class::CURRENT_PERIOD_RETAINED_EARNINGS_LABEL)
      expect(text).to end_with("============\n")
    end
  end
end
