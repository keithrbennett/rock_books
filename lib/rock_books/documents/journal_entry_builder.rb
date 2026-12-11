# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/incorrect_sequence_error'
require_relative '../errors/transaction_not_balanced_error'
require_relative '../types/acct_amount'
require_relative '../types/journal_entry_context'
require_relative 'chart_of_accounts'
require_relative 'journal_entry'

module RockBooks
  JournalEntryBuilder = Struct.new(:journal_entry_context) do
    def journal = journal_entry_context.journal
    def linenum = journal_entry_context.linenum
    def line = journal_entry_context.line
    def chart_of_accounts = journal_entry_context.chart_of_accounts

    # A "token" in this context means an account name and account amount pair, e.g. "pnc.checking 1234.56".
    # @param tokens the account name/amount pairs found in the source text
    # @date transaction date
    # @return array of AcctAmount instances
    def acct_amounts_from_tokens(tokens, date)
      tokens.each_slice(2).map do |(account_code, amount)|
        AcctAmount.create_with_chart_validation(date, account_code, amount,
          journal_entry_context)
      end
    end

    def validate_acct_amount_token_array_size(tokens)
      if tokens.size.odd?
        raise IncorrectSequenceError.new(tokens, journal_entry_context)
      end
    end

    # Converts the amount tokens (odd-numbered positions) in place to BigDecimal.
    # The tokens are left untouched if any amount is invalid.
    # USD amounts are only ever added and negated, so any amount with fractional cents is a data entry error.
    def convert_amounts_to_decimals(tokens, date)
      amount_indexes = (1...tokens.size).step(2).to_a
      decimals = amount_indexes.map do |amount_index|
        amount_string = tokens[amount_index]
        raise ArgumentError unless PLAIN_DECIMAL_REGEX.match?(amount_string)

        RockBooks.to_decimal(amount_string)
      rescue ArgumentError
        raise Error, "Amount conversion or other parse error for #{date}, #{tokens}" \
          "#{journal_entry_context.file_fragment} (line #{linenum})."
      end

      sub_cent_position = decimals.index { |decimal| decimal.round(2) != decimal }
      if sub_cent_position
        raise Error, "Amount '#{tokens[amount_indexes[sub_cent_position]]}' has more than 2 decimal places " \
          "for #{date}" \
          "#{journal_entry_context.file_fragment} (line #{linenum})."
      end

      amount_indexes.zip(decimals).each { |amount_index, decimal| tokens[amount_index] = decimal }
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
    def build_acct_amount_array(date, tokens)
      unless general_journal?
        if journal.account_code.nil?
          raise Error, "An '@account_code: ' line has not yet been specified in this journal" \
            "#{journal_entry_context.file_fragment} (line #{linenum})."
        end

        # Prepend the array with the document account code so that total amount will be associated with it.
        tokens.unshift(journal.account_code)

        # For convenience in regular journals, when there is no split,
        # we permit the user to omit the amount after the
        # account code, since we know it will be equal to the total amount.
        # We add it here, because we *will* need to include it in the data.
        if tokens.size == 3
          tokens << tokens[1]  # copy the total amount to the sole account's amount
        end
      end

      validate_acct_amount_token_array_size(tokens)

      # Tokens in the odd numbered positions are dollar amounts that need to be converted to BigDecimal.
      convert_amounts_to_decimals(tokens, date)

      unless general_journal?
        # As a convenience, all normal journal amounts are entered as positive numbers.
        # This code negates the amounts as necessary so that debits are + and credits are -.
        # In general journals, the debit and credit amounts must be entered correctly already.
        convert_signs_for_debit_credit(tokens)
      end

      acct_amounts_from_tokens(tokens, date)
    end

    def validate_transaction_is_balanced(acct_amounts)
      sum = acct_amounts.sum(ZERO, &:amount)
      unless sum.zero?
        raise TransactionNotBalancedError.new(sum, journal_entry_context)
      end
    end

    def build
      # this is an account line in the form: yyyy-mm-dd 101 blah blah blah
      tokens = line.split
      acct_amount_tokens = tokens[1..]
      date_string = journal.date_prefix + tokens[0]

      raise_date_format_error = -> do
        journal_name = (journal.title.nil? || journal.title.empty?) ?
          journal_entry_context.journal_label : journal.title
        raise Error, "Date string was '#{date_string}' but should be a valid date in the form " \
          'YYYY-MM-DD in ' \
            "journal '#{journal_name}'#{journal_entry_context.file_fragment}, line #{linenum}."
      end

      raise_date_format_error.() if date_string.length != 10

      begin
        date = Date.iso8601(date_string)
      rescue ArgumentError
        raise_date_format_error.()
      end

      unless chart_of_accounts.included_in_period?(date)
        raise DateRangeError.new(date: date, start_date: chart_of_accounts.start_date,
          end_date: chart_of_accounts.end_date, extra_string: journal_entry_context)
      end

      acct_amounts = build_acct_amount_array(date, acct_amount_tokens)
      validate_transaction_is_balanced(acct_amounts)
      JournalEntry.new(date: date, acct_amounts: acct_amounts, doc_short_name: journal.short_name)
    end
  end
end
