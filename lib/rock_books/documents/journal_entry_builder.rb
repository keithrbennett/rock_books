# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/account_not_found_error'
require_relative '../errors/date_range_error'
require_relative '../errors/error_collector'
require_relative '../errors/incorrect_sequence_error'
require_relative '../errors/missing_account_code_error'
require_relative '../errors/missing_date_prefix_error'
require_relative '../errors/transaction_not_balanced_error'
require_relative '../types/acct_amount'
require_relative '../types/entry_line'
require_relative '../types/journal_entry_context'
require_relative 'chart_of_accounts'
require_relative 'journal_entry'

module RockBooks
  # Text that was probably intended as an amount, even if it is not valid as one, e.g. '1,234.56' or '.5'.
  # A whole number could also be an account code.
  AMOUNT_LIKE_REGEX = /\A[-+]?[\d,]*\.?\d+\z/

  JournalEntryBuilder = Struct.new(:journal_entry_context) do
    def journal = journal_entry_context.journal
    def linenum = journal_entry_context.linenum
    def line = journal_entry_context.line
    def chart_of_accounts = journal_entry_context.chart_of_accounts

    # A date prefix in error has already been reported, so it is not used.
    def date_string = (journal.date_prefix_rejected? ? '' : journal.date_prefix) + line.split.first

    # Adds an error for each account code entered on this line that is not in the chart of accounts.
    # The journal's main account is not validated here, since the journal validates it when it
    # parses @account_code; reporting it again for every entry would hide the other errors.
    def validate_account_codes(tokens, collector)
      codes = tokens.each_slice(2).map(&:first)
      codes.shift unless general_journal?
      unknown_codes = codes.uniq.reject { |code| chart_of_accounts.declared?(code) }
      unknown_codes.each { |code| collector.add(AccountNotFoundError.new(code, journal_entry_context)) }
    end

    # Converts the amount tokens (odd-numbered positions) in place to BigDecimal.
    # The tokens are left untouched if any amount is invalid.
    # USD amounts are only ever added and negated, so any amount with fractional cents is a data entry error.
    # @return the tokens, or nil if any amount is invalid, in which case the errors have been added to the collector
    def convert_amounts_to_decimals(tokens, collector)
      amount_indexes = (1...tokens.size).step(2).to_a
      plain, malformed = tokens.values_at(*amount_indexes).uniq.partition do |amount_string|
        PLAIN_DECIMAL_REGEX.match?(amount_string)
      end
      sub_cent = plain.reject { |amount_string| whole_cents?(amount_string) }
      location = "#{journal_entry_context.file_fragment} (line #{linenum})."

      unless malformed.empty?
        collector.add(Error.new("Amount conversion or other parse error for #{date_string}, " \
          "#{tokens.compact}; invalid: #{malformed.map { |amount| "'#{amount}'" }.join(', ')}#{location}"))
      end
      sub_cent.each do |amount_string|
        collector.add(Error.new("Amount '#{amount_string}' has more than 2 decimal places " \
          "for #{date_string}#{location}"))
      end
      return unless malformed.empty? && sub_cent.empty?

      amount_indexes.each { |index| tokens[index] = RockBooks.to_decimal(tokens[index]) }
      tokens
    end

    private def whole_cents?(amount_string)
      decimal = RockBooks.to_decimal(amount_string)
      decimal.round(2) == decimal
    end

    def general_journal?
      journal.doc_type == 'general_journal'
    end

    # Parses raw tokens into { total:, lines: } (input representation, before debit/credit expansion)
    # and validates token sequence, account codes, amount precision, and balance.
    def parse_entry_lines(tokens, collector)
      unless general_journal?
        if journal.account_code.nil? && !journal.account_code_rejected?
          collector.add(MissingAccountCodeError.new(journal_entry_context))
        end

        tokens.unshift(journal.account_code)

        if tokens.size == 3
          tokens << tokens[1]
        end
      end

      if tokens.size.odd?
        collector.add(IncorrectSequenceError.new(tokens.compact, journal_entry_context))
        return
      end

      if total_omitted?(tokens)
        unless chart_of_accounts.declared?(tokens[1])
          collector.add(AccountNotFoundError.new(tokens[1], journal_entry_context))
        end
        collector.add(Error.new("Total amount is missing before account '#{tokens[1]}' for #{date_string}" \
          "#{journal_entry_context.file_fragment} (line #{linenum})."))
        return
      end

      validate_account_codes(tokens, collector)
      return unless convert_amounts_to_decimals(tokens, collector)

      if general_journal?
        lines = tokens.each_slice(2).map do |(code, amount)|
          EntryLine.new(account_code: code, amount: amount)
        end
        { total: nil, lines: lines }
      else
        total = tokens[1]
        lines = tokens.drop(2).each_slice(2).map do |(code, amount)|
          EntryLine.new(account_code: code, amount: amount)
        end
        { total: total, lines: lines }
      end
    end

    private def total_omitted?(tokens)
      return false if general_journal? || tokens.size != 4

      total, code = tokens.values_at(1, 2)
      return false if chart_of_accounts.listed?(code) || !AMOUNT_LIKE_REGEX.match?(code)

      numeric_total = total.match?(/\A[-+$.]*\d/)
      if code.match?(/[.,]/)
        !numeric_total || chart_of_accounts.listed?(total)
      else
        !numeric_total && (chart_of_accounts.listed?(total) || !chart_of_accounts.numeric_codes?)
      end
    end

    def validate_transaction_is_balanced(parsed)
      discrepancy = if general_journal?
        parsed[:lines].sum(ZERO, &:amount)
      else
        main_amount = (journal.debit_or_credit == :debit) ? -parsed[:total] : parsed[:total]
        other_sign = (journal.debit_or_credit == :debit) ? 1 : -1
        main_amount + parsed[:lines].sum(ZERO) { |entry_line| entry_line.amount * other_sign }
      end

      unless discrepancy.zero?
        raise TransactionNotBalancedError.new(discrepancy, journal_entry_context)
      end
    end

    private def date_known?
      !journal.date_prefix_rejected? || date_string.match?(/\A\d{4}-\d/)
    end

    def parse_date
      if journal.date_prefix.empty? && date_string.match?(/\A\d{1,2}(-\d{1,2})?\z/)
        raise MissingDatePrefixError.new(date_string, journal_entry_context)
      end

      date = begin
        Date.iso8601(date_string) if date_string.length == 10
      rescue ArgumentError
        nil
      end

      unless date
        journal_name = (journal.title.nil? || journal.title.empty?) ?
          journal_entry_context.journal_label : journal.title
        raise Error, "Date string was '#{date_string}' but should be a valid date in the form " \
          "YYYY-MM-DD in journal '#{journal_name}'#{journal_entry_context.file_fragment}, line #{linenum}."
      end

      unless chart_of_accounts.included_in_period?(date)
        raise DateRangeError.new(date: date, start_date: chart_of_accounts.start_date,
          end_date: chart_of_accounts.end_date, extra_string: journal_entry_context)
      end

      date
    end

    # Parses an entry line in the form: yyyy-mm-dd ...
    # Raises an error reporting everything found to be wrong with the line.
    # @return the immutable JournalEntry, or nil if its date is unknown because of a date prefix error
    def build
      collector = ErrorCollector.new
      date = collector.collect { parse_date } if date_known?
      parsed = parse_entry_lines(line.split.drop(1), collector)
      collector.collect { validate_transaction_is_balanced(parsed) } if parsed
      collector.raise_if_any

      JournalEntry.new(date: date, total: parsed[:total], lines: parsed[:lines]) if date
    end
  end
end
