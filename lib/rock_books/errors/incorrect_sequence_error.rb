# frozen_string_literal: true

require_relative 'error'
require_relative '../types/journal_entry_context'


module RockBooks
  class IncorrectSequenceError < Error
    attr_accessor :tokens, :journal_entry_context

    def initialize(tokens, journal_entry_context)
      self.tokens = tokens
      self.journal_entry_context = journal_entry_context
      super(to_s)
    end

    def to_s
      ctx = journal_entry_context
      "Incorrect token sequence in journal '#{ctx.journal_label}'#{ctx.file_fragment}, " \
        "line ##{ctx.linenum}: #{tokens.inspect}. Line: '#{ctx.line}'"
    end
  end
end
