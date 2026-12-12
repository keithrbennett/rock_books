# frozen_string_literal: true

require_relative 'error'
require_relative '../types/journal_entry_context'


module RockBooks
  class AccountNotFoundError < Error
    # Similar numeric codes can be numerous, and a long list would hide the likely correction.
    MAX_SUGGESTIONS = 3

    attr_accessor :code, :journal_entry_context

    def initialize(code, journal_entry_context)
      self.code = code
      self.journal_entry_context = journal_entry_context
      super(to_s)
    end

    def to_s
      ctx = journal_entry_context
      "Account code '#{code}' in journal '#{ctx.journal_label}'#{ctx.file_fragment}, line ##{ctx.linenum} " \
        "not found in chart of accounts. Line: '#{ctx.line}'#{suggestion}"
    end

    private def suggestion
      similar_codes = journal_entry_context.chart_of_accounts.similar_codes(code).first(MAX_SUGGESTIONS)
      return '' if similar_codes.empty?

      ". Did you mean #{similar_codes.map { |similar| "'#{similar}'" }.join(' or ')}?"
    end
  end
end
