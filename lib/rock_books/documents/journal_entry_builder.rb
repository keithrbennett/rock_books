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

    # A "token" in this context means an account name and account amount pair, e.g. "pnc.checking 1234.56".
    # @param tokens the account name/amount pairs found in the source text
    # @date transaction date
    # @return array of AcctAmount instances
    def acct_amounts_from_tokens(tokens, date)
      tokens.each_slice(2).map { |(account_code, amount)| AcctAmount.new(date, account_code, amount) }
    end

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

    # For regular journal only, not general journal.
    # This converts the entered signs to the correct debit/credit signs.
    def convert_signs_for_debit_credit(tokens)
      # Adjust the sign of the amount for the main journal account (e.g. the checking account or credit card account)
      # e.g. If it's a checking account, it is an asset, a debit account, and the transaction total
      # will represent a credit to that checking account.
      adjust_sign_for_main_account = ->(amount) do
        (journal.debit_or_credit == :debit) ? -amount : amount
      end

      adjust_sign_for_other_accounts = ->(amount) do
        - adjust_sign_for_main_account.(amount)
      end

      tokens[1] = adjust_sign_for_main_account.(tokens[1])
      (3...tokens.size).step(2) do |amount_index|
        tokens[amount_index] = adjust_sign_for_other_accounts.(tokens[amount_index])
      end
    end

    # Returns an array of AcctAmount instances for the array of tokens.
    #
    # The following applies only to regular (not general) journals:
    #
    # this token array will start with the transaction's total amount
    # and be followed by account/amount pairs.
    #
    # Examples, assuming a line:
    # 2018-05-20  5.79  701  1.23  702  4.56
    #
    # and the journal account is '101', 'D' 'My Checking Account',
    # the following AcctAmoutns will be created:
    # [AcctAmount code: '101', amount: -5.79, AcctAmount code: '701', 1.23, AcctAmount code: '702', 4.56, ]
    #
    # shortcut: if there is only 1 account (that is, it is not a split entry), give it the total amount
    # ['5.79', '701'] --> [AcctAmount code: '101', amount: -5.79, AcctAmount code: '701', 5.79]
    #
    # If the account is a credit account, the signs will be reversed.
    #
    # Errors are added to the collector; if there are any that prevent
    # creating the array, nil is returned.
    def build_acct_amount_array(date, tokens, collector)
      unless general_journal?
        if journal.account_code.nil? && !journal.account_code_rejected?
          collector.add(MissingAccountCodeError.new(journal_entry_context))
        end

        # Prepend the array with the document account code so that total amount will be associated with it.
        # (If it is missing, nil holds its place so that the rest of the line can be checked.)
        tokens.unshift(journal.account_code)

        # For convenience in regular journals, when there is no split,
        # we permit the user to omit the amount after the
        # account code, since we know it will be equal to the total amount.
        # We add it here, because we *will* need to include it in the data.
        if tokens.size == 3
          tokens << tokens[1]  # copy the total amount to the sole account's amount
        end
      end

      # Without complete pairs, we cannot tell which tokens are accounts and which are amounts.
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

      # Tokens in the odd numbered positions are dollar amounts that need to be converted to BigDecimal.
      return unless convert_amounts_to_decimals(tokens, collector)

      unless general_journal?
        # As a convenience, all normal journal amounts are entered as positive numbers.
        # This code negates the amounts as necessary so that debits are + and credits are -.
        # In general journals, the debit and credit amounts must be entered correctly already.
        convert_signs_for_debit_credit(tokens)
      end

      acct_amounts_from_tokens(tokens, date)
    end

    # Whether a line with only an account and an amount was entered, e.g. '2018-05-20  supplies  5.79',
    # so that they are in the positions of the total and the account.
    private def total_omitted?(tokens)
      return false if general_journal? || tokens.size != 4

      total, code = tokens.values_at(1, 2)
      return false if chart_of_accounts.listed?(code) || !AMOUNT_LIKE_REGEX.match?(code)

      numeric_total = total.match?(/\A[-+$.]*\d/)
      if code.match?(/[.,]/)
        !numeric_total || chart_of_accounts.listed?(total)
      else
        # If the chart has numeric account codes, a whole number could be an unknown account following a total,
        # e.g. '701  799', or, if the total is invalid, 'x5  799'. It is then assumed to be an amount only if
        # what precedes it is an account, e.g. 'supplies  5'.
        !numeric_total && (chart_of_accounts.listed?(total) || !chart_of_accounts.numeric_codes?)
      end
    end

    def validate_transaction_is_balanced(acct_amounts)
      sum = acct_amounts.sum(ZERO, &:amount)
      unless sum.zero?
        raise TransactionNotBalancedError.new(sum, journal_entry_context)
      end
    end

    # False if the date depends on a date prefix that has been rejected; one starting with a year,
    # even if invalid (e.g. '2018-5-01'), does not.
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

    # Parses an entry line in the form: yyyy-mm-dd 101 blah blah blah
    # Raises an error reporting everything found to be wrong with the line.
    # @return the entry, or nil if its date is unknown because of a date prefix error already reported
    def build
      collector = ErrorCollector.new
      date = collector.collect { parse_date } if date_known?
      acct_amounts = build_acct_amount_array(date, line.split.drop(1), collector)
      collector.collect { validate_transaction_is_balanced(acct_amounts) } if acct_amounts
      collector.raise_if_any

      JournalEntry.new(date: date, acct_amounts: acct_amounts, doc_short_name: journal.short_name) if date
    end
  end
end
