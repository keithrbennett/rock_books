# frozen_string_literal: true

require_relative '../../constants'

module RockBooks
  module Formats
    OutputFile = Data.define(:path, :content, :binary) do
      def initialize(path:, content:, binary: false) = super
    end

    class BaseFormat
      def name = raise(NotImplementedError)
      def display_name = raise(NotImplementedError)
      def subdir = nil
      def per_report? = !subdir.nil?
      def index_link? = per_report? && name != :html
      def index_href = "../#{subdir}"
      def index_label = "#{display_name} Format"
      def writes_before_reports? = false
      def writes_after_reports? = false
      def before_reports_caption = nil
      def after_reports_caption = nil
      def render_before_reports(_run) = raise(NotImplementedError)
      def render_report(_report, _run) = raise(NotImplementedError)
      def render_after_reports(_run) = raise(NotImplementedError)
      def fixed_output_path(_output_dir) = nil

      def report_path(output_dir, report)
        fragments = [output_dir, subdir, "#{report.short_name}.#{subdir}"]
        fragments.insert(2, SINGLE_ACCT_SUBDIR) if report.single_account
        File.join(*fragments)
      end
    end
  end
end
