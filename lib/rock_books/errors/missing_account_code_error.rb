# frozen_string_literal: true

require_relative 'error'

module RockBooks
  # An entry was found in a regular (not general) journal that has no @account_code.
  class MissingAccountCodeError < Error
    def initialize(journal_entry_context)
      super("An '@account_code: ' line has not yet been specified in this journal" \
            "#{journal_entry_context.file_fragment} (line #{journal_entry_context.linenum}).")
    end
  end
end
