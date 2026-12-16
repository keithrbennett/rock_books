# frozen_string_literal: true

require 'amazing_print'

require_relative '../helpers/erb_helper'
require_relative '../helpers/receipts_hyperlink_converter'
require_relative '../index_html_page'
require_relative 'base_format'

module RockBooks
  module Formats
    class HtmlFormat < BaseFormat
      def name = :html
      def display_name = 'HTML'
      def subdir = 'html'
      def writes_before_reports? = true
      def before_reports_caption = 'Generating index.html'

      def render_before_reports(run)
        path = File.join(run.output_dir, subdir, 'index.html')
        content = IndexHtmlPage.new(
          context:     run.context,
          metadata:    metadata_comment(run.report_metadata('index.html')),
          run_options: run.book_set.run_options,
          formats:     run.formats
        ).generate
        OutputFile.new(path: path, content: content)
      end

      def render_report(report, run)
        path = report_path(run.output_dir, report)
        data = {
          report_body:      report.text,
          title:            "#{report.short_name} Report -- RockBooks",
          metadata_comment: metadata_comment(report.metadata),
        }
        raw = ErbHelper.render_hashes('html/report_page.html.erb', data, {})
        html = ReceiptsHyperlinkConverter.convert(raw, path, single_account: report.single_account)
        OutputFile.new(path: path, content: html)
      end

      private def metadata_comment(metadata)
        "\n" + metadata.ai(colors: :none) + "\n"
      end
    end
  end
end
