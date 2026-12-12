# frozen_string_literal: true

require_relative 'error'

module RockBooks
  # An entry's date lacks a year, or a year and month, and no @date_prefix is in effect to supply it.
  class MissingDatePrefixError < Error
    def initialize(date_string, journal_entry_context)
      super("Date '#{date_string}' is incomplete, and no '@date_prefix: ' is in effect" \
            "#{journal_entry_context.file_fragment} (line #{journal_entry_context.linenum}). " \
            'Any more incomplete dates in this journal are not reported.')
    end
  end
end
