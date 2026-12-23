# frozen_string_literal: true

require_relative '../../serialization/results_serializer'
require_relative 'base_format'

module RockBooks
  module Formats
    class JsonFormat < BaseFormat
      FILENAME = 'reports.json'

      def name = :json
      def display_name = 'JSON'
      def subdir = 'json'
      def per_report? = false
      def index_link? = true
      def index_href = "../#{subdir}/#{FILENAME}"
      def writes_after_reports? = true
      def after_reports_caption = "Generating #{subdir}/#{FILENAME}"

      def fixed_output_path(output_dir)
        File.join(output_dir, subdir, FILENAME)
      end

      def render_after_reports(run)
        OutputFile.new(
          path:    fixed_output_path(run.output_dir),
          content: Serialization::ResultsSerializer.run_to_json(run)
        )
      end
    end
  end
end
