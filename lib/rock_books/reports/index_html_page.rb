# frozen_string_literal: true

require_relative '../constants'
require_relative 'helpers/text_report_helper'
require_relative 'report_context'


module RockBooks
  class IndexHtmlPage
    include TextReportHelper

    attr_reader :context, :data

    def initialize(report_context, metadata, run_options)
      @context = report_context
      @data = {
        metadata:          metadata,
        journals:          context.journals,
        chart_of_accounts: context.chart_of_accounts,
        receipts_enabled:  RockBooks.receipts_enabled?(run_options),
      }
    end

    def generate
      webized_generate_message_lines = template_presentation_context[:generated].split("\n")
      presentation_context = template_presentation_context.merge(
        { generated: webized_generate_message_lines }
      )
      ErbHelper.render_hashes('html/index.html.erb', data, presentation_context)
    end
  end
end
