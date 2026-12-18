# frozen_string_literal: true

require 'forwardable'
require_relative '../constants'
require_relative '../errors/error'
require_relative '../documents/journal_entry'
require_relative '../filters/acct_amount_filters'
require_relative 'acct_amount'

module RockBooks
  # Computed debit/credit expansion of a JournalEntry in the context of its owning Journal.
  # Derived on demand via Journal#expand_entry; never serialized in "documents" or "data".
  ExpandedEntry = Data.define(:entry, :doc_short_name, :acct_amounts)
  class ExpandedEntry
    extend Forwardable

    def_delegators :entry, :date, :total, :lines, :description, :receipts, :description_with_receipts

    def initialize(entry:, acct_amounts:, doc_short_name: nil)
      unless entry.is_a?(JournalEntry)
        raise Error, "ExpandedEntry entry must be a JournalEntry, got #{entry.class}."
      end

      unless doc_short_name.nil? || doc_short_name.is_a?(String)
        raise Error, "ExpandedEntry doc_short_name must be a String or nil, got #{doc_short_name.class}."
      end

      unless acct_amounts.is_a?(Array) && acct_amounts.all?(AcctAmount)
        raise Error, 'ExpandedEntry acct_amounts must be an Array of AcctAmount.'
      end

      super(
        entry:          entry,
        doc_short_name: doc_short_name.is_a?(String) ? doc_short_name.dup.freeze : nil,
        acct_amounts:   acct_amounts.dup.freeze
      )
    end

    def self.entries_acct_amounts(entries)
      entries.flat_map(&:acct_amounts)
    end

    def self.entries_containing_account_code(entries, account_code)
      entries.select { |entry| entry.contains_account?(account_code) }
    end

    def self.total_for_code(entries, account_code)
      entries.sum(ZERO) { |entry| entry.total_for_code(account_code) }
    end

    # Returns a new array; the argument is not modified.
    def self.sorted_by_amount_descending(entries)
      entries.sort_by do |entry|
        [-entry.total_absolute_value, entry.doc_short_name.to_s]
      end
    end

    # Returns a new array; the argument is not modified.
    def self.sorted_by_date(entries)
      entries.sort_by { |entry| [entry.date, entry.doc_short_name.to_s] }
    end

    def total_for_code(account_code)
      acct_amounts_with_code(account_code).sum(ZERO, &:amount)
    end

    def acct_amounts_with_code(account_code)
      AcctAmount.filter(acct_amounts, AcctAmountFilters.account_code(account_code))
    end

    def total_amount
      acct_amounts.sum(ZERO, &:amount)
    end

    # Gets the absolute value of the positive (or negative) amounts in this entry.
    # This is used to sort by transaction amount, since total of all amounts will always be zero.
    def total_absolute_value
      acct_amounts.map(&:amount).select(&:positive?).sum(ZERO)
    end

    def balanced?
      total_amount.zero?
    end

    def contains_account?(account_code)
      acct_amounts.any? { |acct_amount| acct_amount.code == account_code }
    end
  end
end
