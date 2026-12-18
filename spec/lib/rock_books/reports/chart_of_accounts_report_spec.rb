# frozen_string_literal: true

require 'spec_helper'
require 'ostruct'
require_relative '../../../../lib/rock_books/documents/book_set'
require_relative '../../../../lib/rock_books/reports/chart_of_accounts_report'
require_relative '../../../../lib/rock_books/reports/report_context'

RSpec.describe RockBooks::ChartOfAccountsReport do
  it 'shows the title once and aligns the columns, even if all codes are shorter than the Code heading' do
    chart = RockBooks::ChartOfAccounts.from_string(<<~CHART)
      @doc_type: chart_of_accounts
      @title: 2020 Chart
      @entity: Test Corp
      @start_date: 2020-01-01
      @end_date: 2020-12-31
      ck A Checking
      cc L Visa Card
    CHART
    context = RockBooks::ReportContext.new(
      RockBooks::BookSet.new(chart_of_accounts: chart, journals: [])
    )
    data = { title: chart.title, accounts: chart.accounts }

    report = described_class.new(data: data, context: context).generate

    expect(report.scan('2020 Chart').size).to eq(1)
    expect(report).to end_with(<<~TABLE)
      Code   Type        Name
      ----   ----        ----
      ck     Asset       Checking
      cc     Liability   Visa Card
    TABLE
  end
end
