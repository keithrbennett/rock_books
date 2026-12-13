# frozen_string_literal: true

require_relative 'helpers/erb_helper'
require_relative 'helpers/text_report_helper'

module RockBooks
  class ChartOfAccountsReport
    include TextReportHelper

    attr_reader :data, :context


    def initialize(data:, context:)
      @data = data
      @context = context
    end

    def generate
      presentation_context = template_presentation_context.merge(fn_format_row: method(:format_row))
      ErbHelper.render_hashes('text/chart_of_accounts.txt.erb', data, presentation_context)
    end


    # e.g. "tr.mileage     Expense     Travel - Mileage Allowance"
    private def format_row(code, type, name)
      code_width = [max_account_code_length, 'Code'.length].max
      format("%-#{code_width}s   %-9s   %s", code, type, name)
    end
  end
end
