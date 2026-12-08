# frozen_string_literal: true

require_relative '../constants'
require_relative 'error'

module RockBooks
  class TransactionNotBalancedError < Error
    attr_reader :discrepancy, :journal_entry_context

    def initialize(discrepancy, journal_entry_context)
      @discrepancy = RockBooks.to_decimal(discrepancy)
      @journal_entry_context = journal_entry_context
      super(to_s)
    end

    def to_s
      "Transaction not balanced; discrepancy is #{RockBooks.format_amount(discrepancy)}. " \
        "Context: #{journal_entry_context}"
    end
  end
end
