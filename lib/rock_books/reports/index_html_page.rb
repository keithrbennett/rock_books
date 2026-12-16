# frozen_string_literal: true

require_relative '../constants'
require_relative 'helpers/text_report_helper'
require_relative 'report_context'


module RockBooks
  class IndexHtmlPage
    include TextReportHelper

    attr_reader :context, :data

    def initialize(context:, metadata:, run_options:, formats: [])
      @context = context
      other_formats = resolve_formats(formats).select(&:index_link?)
      other_format_links = other_formats.map do |fmt|
        { href: "../#{fmt.subdir}", label: "#{fmt.display_name} Format" }
      end
      @data = {
        metadata:              metadata,
        journals:              context.journals,
        chart_of_accounts:     context.chart_of_accounts,
        receipts_enabled:      RockBooks.receipts_enabled?(run_options),
        other_formats:         other_format_links,
        other_formats_heading: build_other_formats_heading(other_formats.map(&:display_name)),
      }
    end

    def generate
      webized_generate_message_lines = template_presentation_context[:generated].split("\n")
      presentation_context = template_presentation_context.merge(
        { generated: webized_generate_message_lines }
      )
      ErbHelper.render_hashes('html/index.html.erb', data, presentation_context)
    end

    private def resolve_formats(formats)
      return [] if formats.nil? || formats == []

      require_relative 'output_formats'
      OutputFormats.resolve(formats)
    end

    private def build_other_formats_heading(names)
      case names.size
      when 0 then nil
      when 1 then "Reports in #{names.first} Format"
      when 2 then "Reports in #{names[0]} and #{names[1]} Formats"
      else "Reports in #{names[0..-2].join(', ')}, and #{names.last} Formats"
      end
    end
  end
end
