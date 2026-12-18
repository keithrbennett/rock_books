# frozen_string_literal: true

require 'date'
require 'json'
require_relative '../constants'
require_relative '../errors/error'
require_relative '../types/entry_line'

module RockBooks
  # Immutable canonical input representation of a single journal entry.
  # Regular journal entries carry `total` (as written in the journal's own sign
  # convention) and `lines` (the counter-account lines). General journal entries
  # have `total: nil` and list every account in `lines`.
  JournalEntry = Data.define(:date, :total, :lines, :description, :receipts)
  class JournalEntry
    def initialize(date:, lines:, total: nil, description: '', receipts: [])
      validate_date(date)
      normalized_total = total.nil? ? nil : RockBooks.normalize_exact_amount(total)
      validated_lines = validate_lines(lines)
      validate_balance(normalized_total, validated_lines)
      validated_description = validate_description(description)
      validated_receipts = validate_receipts(receipts)

      super(
        date:        date,
        total:       normalized_total,
        lines:       validated_lines,
        description: validated_description,
        receipts:    validated_receipts
      )
    end

    def line_total
      lines.sum(ZERO, &:amount)
    end

    def split?
      lines.size > 1
    end

    def regular?
      !total.nil?
    end

    def general?
      total.nil?
    end

    def description_lines
      description.empty? ? [] : description.split("\n")
    end

    # Renders description followed by Receipt: lines, each terminated with "\n",
    # for report display once Receipt: lines are stored only in `receipts`.
    def description_with_receipts
      parts = []
      unless description.empty?
        parts << (description.end_with?("\n") ? description : "#{description}\n")
      end
      receipts.each { |receipt| parts << "Receipt: #{receipt}\n" }
      parts.join
    end

    def to_h
      hash = { 'date' => date.iso8601 }
      hash['total'] = RockBooks.format_amount(total) unless total.nil?
      hash['lines'] = lines.map(&:to_h)
      hash['description'] = description unless description.empty?
      hash['receipts'] = receipts.dup unless receipts.empty?
      hash
    end

    # Legacy JSON helper kept until Step 5 replaces legacy serialization.
    def to_json(*)
      to_h.to_json(*)
    end

    private def validate_date(value)
      unless value.is_a?(Date)
        raise Error, "Journal entry date must be a Date, got #{value.class}."
      end
    end

    private def validate_lines(value)
      unless value.is_a?(Array) && !value.empty? && value.all?(EntryLine)
        raise Error, 'Journal entry must have at least one EntryLine.'
      end

      value.dup.freeze
    end

    private def validate_balance(expected_total, entry_lines)
      sum = entry_lines.sum(ZERO, &:amount)
      if expected_total.nil?
        unless sum.zero?
          raise Error, "General journal entry lines must sum to 0.00 (got #{RockBooks.format_amount(sum)})."
        end
      elsif sum != expected_total
        raise Error, "Regular journal entry lines sum (#{RockBooks.format_amount(sum)}) " \
          "does not equal total (#{RockBooks.format_amount(expected_total)})."
      end
    end

    private def validate_description(value)
      unless value.is_a?(String)
        raise Error, "Journal entry description must be a String, got #{value.class}."
      end

      value.dup.freeze
    end

    private def validate_receipts(value)
      unless value.is_a?(Array) && value.all? { |r| r.is_a?(String) && !r.empty? }
        raise Error, 'Journal entry receipts must be an Array of non-empty Strings.'
      end

      value.map { |r| r.dup.freeze }.freeze
    end
  end
end
