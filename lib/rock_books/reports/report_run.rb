# frozen_string_literal: true

require_relative '../constants'
require_relative 'data/bs_is_data'
require_relative 'data/receipts_report_data'

module RockBooks
  # Scoped to a single BookSetReporter#generate call so memoized data never leaks across runs.
  class ReportRun
    attr_reader :book_set, :run_options, :context, :output_dir, :formats

    def initialize(book_set:, run_options:, context:, output_dir:, formats:)
      @book_set = book_set
      @run_options = run_options
      @context = context
      @output_dir = output_dir
      @formats = formats
    end

    def bs_is_data
      @bs_is_data ||= BsIsData.new(context)
    end

    def receipts_data
      return nil unless RockBooks.receipts_enabled?(run_options)

      @receipts_data ||= ReceiptsReportData.new(
        all_entries: book_set.all_entries,
        receipt_dir: run_options.receipt_dir
      ).fetch
    end

    def report_metadata(doc_short_name)
      {
        RBCreator:      "RockBooks v#{context.version} (#{PROJECT_URL})",
        RBEntity:       context.entity,
        RBCreated:      context.report_time.to_s,
        RBDocumentCode: doc_short_name.to_s,
      }
    end
  end
end
