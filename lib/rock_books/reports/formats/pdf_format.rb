# frozen_string_literal: true

require_relative '../../constants'
require_relative 'base_format'

require 'prawn'

module RockBooks
  module Formats
    class PdfFormat < BaseFormat
      FONT_FILESPEC = File.absolute_path(
        File.join(File.dirname(__FILE__), '..', '..', '..', '..', 'assets', 'fonts',
          'JetBrainsMono-Medium.ttf')
      )

      def name = :pdf
      def display_name = 'PDF'
      def subdir = 'pdf'

      def render_report(report, run)
        pdf = render_prawn_document(report.text, report.metadata)
        OutputFile.new(path: report_path(run.output_dir, report), content: pdf, binary: true)
      end

      # Renders the PDF in memory (as Prawn::Document.generate would) so that writing
      # it can be separated from rendering it.
      def render_prawn_document(report_text, metadata)
        Prawn::Document.new(info: metadata) do
          font(FONT_FILESPEC, size: 10)
          unicode_nonbreaking_space = "\u00A0"
          text(report_text.gsub(' ', unicode_nonbreaking_space))
        end.render
      end
    end
  end
end
