# frozen_string_literal: true

require_relative 'error'
require_relative '../types/journal_entry_context'


module RockBooks
  class AccountNotFoundError < Error
    # Similar numeric codes can be numerous, and a long list would hide the likely correction.
    MAX_SUGGESTIONS = 3

    attr_accessor :code, :journal_entry_context

    def initialize(code, journal_entry_context = nil, location: nil, chart_of_accounts: nil)
      self.code = code
      self.journal_entry_context = journal_entry_context
      @location = location
      @chart_of_accounts = chart_of_accounts
      super(to_s)
    end

    def to_s
      if journal_entry_context
        ctx = journal_entry_context
        "Account code '#{code}' in journal '#{ctx.journal_label}'#{ctx.file_fragment}, " \
          "line ##{ctx.linenum} not found in chart of accounts. Line: '#{ctx.line}'#{suggestion}"
      else
        "Account code '#{code}' at #{@location} not found in chart of accounts#{suggestion}"
      end
    end

    private def suggestion
      chart = journal_entry_context ? journal_entry_context.chart_of_accounts : @chart_of_accounts
      return '' unless chart

      similar_codes = chart.similar_codes(code).first(MAX_SUGGESTIONS)
      return '' if similar_codes.empty?

      ". Did you mean #{similar_codes.map { |similar| "'#{similar}'" }.join(' or ')}?"
    end
  end
end
