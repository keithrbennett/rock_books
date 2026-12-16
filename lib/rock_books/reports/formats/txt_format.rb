# frozen_string_literal: true

require_relative 'base_format'

module RockBooks
  module Formats
    class TxtFormat < BaseFormat
      def name = :txt
      def display_name = 'Text'
      def subdir = 'txt'

      def render_report(report, run)
        OutputFile.new(path: report_path(run.output_dir, report), content: report.text)
      end
    end
  end
end
