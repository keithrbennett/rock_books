# frozen_string_literal: true

require 'amazing_print'

require_relative '../errors/error'
require_relative '../reports/data/receipts_report_data'

module RockBooks
  # Implements the 'receipts' command: in interactive mode it returns the requested
  # receipt data; otherwise it prints it.
  class ReceiptsCommand
    # The receipt lists each option selects, in the order they are printed.
    LISTS_BY_OPTION = {
      'a' => %i[missing existing unused],
      'm' => %i[missing],
      'e' => %i[existing],
      'u' => %i[unused],
      'x' => %i[missing unused],
    }.freeze

    INVALID_OPTION_MESSAGE = <<~MESSAGE.chomp.freeze
      Invalid option for receipts. Must be one of:
        'a' - all
        'm' - missing
        'e' - existing
        'u' - unused
        'x' - errors (missing/unused)
    MESSAGE

    def initialize(receipt_dir:, interactive_mode:)
      @receipt_dir = receipt_dir
      @interactive_mode = interactive_mode
    end

    # @param option a key of LISTS_BY_OPTION, as a string or symbol
    # @yieldreturn the journal entries (block required); not called if the option is invalid, so that a
    #   mistyped option does not load the book set
    # @return in interactive mode, the list itself if the option selects only one,
    #   else a hash of the lists by name; otherwise nil
    def call(option)
      list_names = LISTS_BY_OPTION[option.to_s]
      return handle_invalid_option unless list_names

      data = ReceiptsReportData.new(all_entries: yield, receipt_dir: @receipt_dir).fetch

      if @interactive_mode
        # data.keys first, to keep the data's own key order
        list_names.one? ? data[list_names.first] : data.slice(*(data.keys & list_names))
      else
        list_names.each { |name| print_list(name, data[name]) }
        nil
      end
    end

    private def print_list(name, list)
      puts "\n\n#{name.to_s.capitalize} Receipts:"
      ap list
    end

    # A mistyped option should not end an interactive session.
    private def handle_invalid_option
      raise Error, INVALID_OPTION_MESSAGE unless @interactive_mode

      puts INVALID_OPTION_MESSAGE
    end
  end
end
