# frozen_string_literal: true

require_relative 'helpers/erb_helper'
require_relative 'helpers/text_report_helper'

module RockBooks
  # Reports the balance sheet as of the specified date.
  # Unlike other reports, we need to process transactions from the beginning of time
  # in order to calculate the correct balances, so we ignore the global $filter.
  class BalanceSheet
    include TextReportHelper
    include ErbHelper

    # Label for the equity line holding the reporting period's net income,
    # which has not yet been closed into retained earnings.
    CURRENT_PERIOD_RETAINED_EARNINGS_LABEL = 'Current Period Retained Earnings (Tentative)'

    attr_accessor :context, :data

    def initialize(report_context, data)
      @context = report_context
      @data = data
    end

    def generate
      presentation_context = template_presentation_context.merge(
        current_period_retained_earnings_label: CURRENT_PERIOD_RETAINED_EARNINGS_LABEL
      )
      ErbHelper.render_hashes('text/balance_sheet.txt.erb', data, presentation_context)
    end
  end
end
