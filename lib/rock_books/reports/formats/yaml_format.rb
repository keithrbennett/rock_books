# frozen_string_literal: true

require_relative '../../serialization/results_serializer'
require_relative 'base_format'

module RockBooks
  module Formats
    class YamlFormat < BaseFormat
      FILENAME = 'reports.yaml'

      def name = :yaml
      def display_name = 'YAML'
      def subdir = 'yaml'
      def per_report? = false
      def index_link? = true
      def index_href = "../#{subdir}/#{FILENAME}"
      def writes_after_reports? = true
      def after_reports_caption = "Generating #{subdir}/#{FILENAME}"

      def render_after_reports(run)
        path = File.join(run.output_dir, subdir, FILENAME)
        OutputFile.new(path: path, content: Serialization::ResultsSerializer.run_to_yaml(run))
      end
    end
  end
end
