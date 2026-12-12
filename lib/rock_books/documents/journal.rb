# frozen_string_literal: true

require 'date'
require 'json'
require 'yaml'

require_relative '../constants'
require_relative '../errors/account_not_found_error'
require_relative '../errors/error_collector'
require_relative '../errors/missing_account_code_error'
require_relative '../errors/missing_date_prefix_error'
require_relative '../helpers/parse_helper'
require_relative '../types/acct_amount'
require_relative '../types/journal_entry_context'
require_relative 'journal_entry'
require_relative 'journal_entry_builder'

module RockBooks
  # The journal will create journal entries, each of which containing an array of account/amount objects,
  # copying the entry date to them.
  #
  # Warning: Any line beginning with a number will be assumed to be the date of a data line for an entry,
  # so descriptions cannot begin with a number.
  class Journal
    def self.from_file(chart_of_accounts, file)
      new(chart_of_accounts, ParseHelper.read_lines(file), filespec: file)
    end

    def self.from_string(chart_of_accounts, string)
      new(chart_of_accounts, string.split("\n"))
    end

    # Returns the entries in the specified documents, sorted by date and document short name,
    # optionally filtered with the specified filter.
    def self.entries_in_documents(documents, filter: nil)
      entries = documents.each_with_object([]) do |document, entries|
        entries << document.entries
      end.flatten

      if filter
        entries = entries.select { |entry| filter.(entry) }
      end

      JournalEntry.sorted_by_date(entries)
    end

    def self.acct_amounts_in_documents(documents, entries_filter: nil, acct_amounts_filter: nil)
      entries = entries_in_documents(documents, filter: entries_filter)

      acct_amounts = entries.each_with_object([]) do |entry, acct_amounts|
        acct_amounts << entry.acct_amounts
      end.flatten

      if acct_amounts_filter
        acct_amounts = AcctAmount.filter(acct_amounts, acct_amounts_filter)
      end

      acct_amounts
    end


    DOC_TYPES = %w[journal general_journal].freeze
    VALID_DEBIT_OR_CREDIT = %i[debit credit].freeze
    PERMITTED_SHORT_NAME_REGEX = /\A\w[\w.-]*\z/

    # The beginning of a YYYY-MM-DD date. Since an entry line starts with a digit,
    # the prefix must end where a digit comes next, e.g. '2018-' or '2018-05-' but not '2018-05'.
    DATE_PREFIX_REGEX = /\A(\d{0,3}|\d{4}-[01]?|\d{4}-(0[1-9]|1[0-2])-[0-3]?)\z/

    # Matches date_prefix and probable misspellings of it, e.g. 'date_prefx', 'date-prefix', 'Date_Prefix'.
    # It does not match other names such as 'date_printed', 'date_prepared', or 'date_prefixes'. A digit may follow
    # immediately, so that a value without a separator is recognized, e.g. '@date_prefix2018-'.
    DATE_PREFIX_NAME_REGEX = /date[_.-]?p[re]{1,3}f+[a-z]{0,2}x?(?![a-z_])/i

    # A directive, in error, that was probably intended to be @date_prefix. Captures its value.
    MISSPELLED_DATE_PREFIX_REGEX = /\A@?(?:#{DATE_PREFIX_NAME_REGEX}|prefix(?![\w.-]))[\s:]*(?<value>.*)\z/i

    # Directives, other than @doc_type (see ParseHelper), with the colon missing or misplaced, or the '@' missing. These would otherwise be taken for
    # description text. ('title:' without the '@' is not included, since a description could contain it, nor is
    # 'prefix' unless followed by what looks like a date prefix.)
    MALFORMED_DIRECTIVE_REGEX = /
      \A(
        @(title|short_name|account_code|debit_or_credit|prefix)(?![\w.-]) |
        @#{DATE_PREFIX_NAME_REGEX} |
        (short_name|account_code|debit_or_credit)\s*: |
        #{DATE_PREFIX_NAME_REGEX}\s*[:\d] |
        prefix\s*:?\s*\d{4}-
      )
    /xi

    # These are caused by a missing directive, and so would otherwise be reported for every entry.
    ERRORS_REPORTED_ONCE = [MissingAccountCodeError, MissingDatePrefixError].freeze

    attr_reader :short_name, :account_code, :chart_of_accounts, :date_prefix, :debit_or_credit, :doc_type,
      :title, :entries, :filespec

    # short_name is a name that will appear on reports identifying the journal from which a transaction comes
    #
    # All lines are parsed even if some are in error. If an error_collector is passed, the errors are added to it,
    # and the journal, if there were any, is incomplete and fit only for further validation;
    # otherwise an error reporting all of them is raised.
    def initialize(chart_of_accounts, input_lines, filespec: nil, error_collector: nil)
      collector = error_collector || ErrorCollector.new
      @chart_of_accounts = chart_of_accounts
      @filespec = filespec
      @entries = []
      @date_prefix = ''
      @reported_once = [] # the members of ERRORS_REPORTED_ONCE that have been reported
      input_lines.each_with_index do |line, linenum|
        context = JournalEntryContext.new(self, linenum + 1, line)
        collector.collect { parse_line(context) }
      end
      collector.raise_if_any unless error_collector
    end

    # Whether the short name, or the directive intended to set it, has been reported as an error,
    # and so needs no more validation.
    def short_name_rejected? = !!@short_name_rejected

    # Whether a directive intended to set the title or account code has been reported as an error,
    # so that if there is no other, the value should not also be reported as missing.
    def title_rejected? = !!@title_rejected
    def account_code_rejected? = !!@account_code_rejected

    # Whether the date prefix now in effect has been reported as an error, so that dates using it cannot be checked.
    def date_prefix_rejected? = !!@date_prefix_rejected

    def parse_line(journal_entry_context)
      line = journal_entry_context.line
      stripped = line.strip
      file_fragment = filespec ? " in '#{filespec}'" : ''
      case stripped
      when /^@doc_type:/
        candidate = stripped.split(/^@doc_type:/, 2).last.strip
        unless DOC_TYPES.include?(candidate)
          raise Error, "Invalid journal @doc_type value '#{candidate}'#{file_fragment} " \
            "(line #{journal_entry_context.linenum}). Must be one of: #{DOC_TYPES.join(', ')}."
        end

        @doc_type = candidate
      when ParseHelper::MALFORMED_DOC_TYPE_REGEX
        raise Error, "Malformed directive '#{stripped}'#{file_fragment} " \
          "(line #{journal_entry_context.linenum}). Must be in the form '@doc_type: value'."
      when /^@account_code:/
        @account_code = stripped.split(/^@account_code:/, 2).last.strip

        unless chart_of_accounts.declared?(@account_code)
          raise AccountNotFoundError.new(@account_code, journal_entry_context)
        end

        # if debit or credit has not yet been specified, inherit the setting from the account:
        # (the account is absent from the chart if its line there was in error)
        if chart_of_accounts.include?(@account_code)
          @debit_or_credit ||= chart_of_accounts.debit_or_credit_for_code(@account_code)
        end

      when /^@title:/
        @title = stripped.split(/^@title:/, 2).last.strip
      when /^@short_name:/
        candidate = stripped.split(/^@short_name:/, 2).last.strip
        collector = ErrorCollector.new
        if @entry_found
          collector.add(Error.new('@short_name directive must appear before any transaction entries' \
            "#{file_fragment} (line #{journal_entry_context.linenum})."))
        end
        unless PERMITTED_SHORT_NAME_REGEX.match?(candidate)
          collector.add(Error.new("Journal short_name '#{candidate}'#{file_fragment} " \
            "(line #{journal_entry_context.linenum}) must start with a word character and contain " \
            'only letters, digits, underscores, hyphens, and periods.'))
        end

        # Set even if in error, so that the name is not also reported as missing.
        unless @entry_found && @short_name
          @short_name = candidate
          @short_name_rejected = collector.errors.any?
        end

        collector.raise_if_any
      when /^@date_prefix:/
        @date_prefix = stripped.split(/^@date_prefix:/, 2).last.strip
        @date_prefix_rejected = !DATE_PREFIX_REGEX.match?(@date_prefix)
        if @date_prefix_rejected
          raise Error, "Invalid @date_prefix value '#{@date_prefix}'#{file_fragment} " \
            "(line #{journal_entry_context.linenum}). Must be the beginning of a YYYY-MM-DD date, " \
            "including any hyphen before the rest of the date, e.g. '2018-' or '2018-05-'."
        end
      when /^@debit_or_credit:/
        data = stripped.split(/^@debit_or_credit:/, 2).last.strip
        sym = data.to_sym
        unless VALID_DEBIT_OR_CREDIT.include?(sym)
          raise Error, "Invalid @debit_or_credit value '#{data}'#{file_fragment} " \
            "(line #{journal_entry_context.linenum}). Must be 'debit' or 'credit'."
        end

        @debit_or_credit = sym
      when /\A@[A-Za-z_][\w.-]*:/
        salvage_directive(stripped)
        raise Error, "Unrecognized directive '#{stripped}'#{file_fragment} " \
          "(line #{journal_entry_context.linenum})"
      when MALFORMED_DIRECTIVE_REGEX
        salvage_directive(stripped)
        raise Error, "Malformed directive '#{stripped}'#{file_fragment} " \
          "(line #{journal_entry_context.linenum}). Must be in the form '@name: value'."
      when /^$/
        # ignore empty line
      when /^#/
        # ignore comment line
      when /^\d/  # a date/acct/amount line starting with a number
        @entry_found = true
        @current_entry = nil # in case of error, so that description lines are not added to the previous entry
        @current_entry = build_entry(journal_entry_context)
        entries << @current_entry if @current_entry
      else # Text line(s) to be attached to the most recently parsed transaction
        unless @entry_found
          # Report only the first such line, since the others are probably part of the same text.
          return if @orphan_text_reported

          @orphan_text_reported = true
          raise Error, "Entry for this description cannot be found#{file_fragment} " \
            "(line #{journal_entry_context.linenum}): #{line}"
        end

        return unless @current_entry # the entry was in error, and has been reported

        @current_entry.description << line << "\n"

        if /^Receipt:/.match?(stripped)
          receipt_spec = stripped.split(/^Receipt:/, 2).last.strip
          @current_entry.receipts << receipt_spec unless receipt_spec.empty?
        end
      end
    rescue RockBooks::Error
      raise
    rescue
      $stderr.puts "Error occurred parsing:\n#{journal_entry_context}\n\n"
      raise
    end

    # Given a directive in error, prevents its consequences from being reported as more errors.
    private def salvage_directive(directive)
      case directive
      when /\A@?short_name(?![\w.-])/i
        @short_name_rejected = true if @short_name.nil?
      when /\A@?title(?![\w.-])/i
        @title_rejected = true
      when /\A@?account_code(?![\w.-])/i
        @account_code_rejected = true
      else
        adopt_if_date_prefix(directive)
      end
    end

    # If the directive, which is in error, was probably intended to be @date_prefix, uses its value, so that
    # the date of every entry that depends on it is not also reported.
    private def adopt_if_date_prefix(directive)
      match = MISSPELLED_DATE_PREFIX_REGEX.match(directive)
      return unless match

      @date_prefix = match[:value]
      @date_prefix_rejected = @date_prefix.empty? || !DATE_PREFIX_REGEX.match?(@date_prefix)
    end

    # @return the entry, or nil if it could not be built only because of errors already reported
    private def build_entry(journal_entry_context)
      JournalEntryBuilder.new(journal_entry_context).build
    rescue Error => e
      collector = ErrorCollector.new
      e.errors.each { |error| collector.add(error) unless @reported_once.include?(error.class) }
      @reported_once |= e.errors.map(&:class) & ERRORS_REPORTED_ONCE
      collector.raise_if_any
    end

    def acct_amounts
      entries.each_with_object([]) { |entry, acct_amounts|  acct_amounts << entry.acct_amounts }.flatten
    end

    def totals_by_account
      acct_amounts.each_with_object(Hash.new(ZERO)) { |aa, totals| totals[aa.code] += aa.amount }
    end

    def total_amount
      AcctAmount.total_amount(acct_amounts)
    end

    def to_s
      super.to_s + ': ' +
        {
          account_code:    account_code,
          debit_or_credit: debit_or_credit,
          title:           title,
        }.to_s
    end

    def to_h
      {
        title:           title,
        account_code:    account_code,
        debit_or_credit: debit_or_credit,
        doc_type:        doc_type,
        date_prefix:     date_prefix,
        entries:         entries,
      }
    end

    def to_json(*) = to_h.to_json(*)
    def to_yaml = to_h.to_yaml

    def ==(other)
      # excluding date_prefix from this test intentionally because it does not
      # affect the parsed data.
      short_name == other.short_name &&
        account_code      == other.account_code        &&
        chart_of_accounts == other.chart_of_accounts   &&
        debit_or_credit   == other.debit_or_credit     &&
        doc_type          == other.doc_type            &&
        title             == other.title               &&
        entries           == other.entries
    end
  end
end
