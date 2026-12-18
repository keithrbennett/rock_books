# frozen_string_literal: true

require 'date'
require 'json'
require 'yaml'

require_relative '../constants'
require_relative '../errors/error'
require_relative '../errors/missing_account_code_error'
require_relative '../errors/missing_date_prefix_error'
require_relative '../types/acct_amount'
require_relative '../types/expanded_entry'
require_relative '../types/text_block'
require_relative 'journal_entry'

module RockBooks
  # Immutable canonical model of a journal (regular or general).
  # Holds input JournalEntry and TextBlock items; debit/credit AcctAmount postings
  # are computed on demand via #expand_entry and #expanded_entries.
  class Journal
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

    # Directives, other than @doc_type (see ParseHelper), with the colon missing or misplaced, or the '@' missing.
    # These would otherwise be taken for description text. ('title:' without the '@' is not included, since a
    # description could contain it, nor is 'prefix' unless followed by what looks like a date prefix.)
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

    def self.from_file(chart_of_accounts, file, stderr: $stderr)
      require_relative '../text/journal_parser'
      Text::JournalParser.parse_file(chart_of_accounts, file, stderr: stderr)
    end

    def self.from_string(chart_of_accounts, string, stderr: $stderr)
      require_relative '../text/journal_parser'
      Text::JournalParser.parse_string(chart_of_accounts, string, stderr: stderr)
    end

    # Returns the expanded entries in the specified documents, sorted by date and document short name,
    # optionally filtered with the specified filter.
    def self.entries_in_documents(documents, filter: nil)
      entries = documents.flat_map(&:expanded_entries)

      if filter
        entries = entries.select { |entry| filter.(entry) }
      end

      ExpandedEntry.sorted_by_date(entries)
    end

    def self.acct_amounts_in_documents(documents, entries_filter: nil, acct_amounts_filter: nil)
      entries = entries_in_documents(documents, filter: entries_filter)
      acct_amounts = entries.flat_map(&:acct_amounts)

      if acct_amounts_filter
        acct_amounts = AcctAmount.filter(acct_amounts, acct_amounts_filter)
      end

      acct_amounts
    end

    attr_reader :doc_type, :text_file_name, :title, :short_name, :account_code, :debit_or_credit,
      :items, :entries, :expanded_entries

    # Canonical immutable model constructor.
    def initialize(doc_type:, title:, short_name:, items:, account_code: nil, debit_or_credit: nil,
      text_file_name: nil)
      validate_doc_type(doc_type)
      @doc_type = doc_type.dup.freeze
      @title = validate_single_line_string(title, 'title')
      @short_name = validate_short_name(short_name)
      @text_file_name = RockBooks.validate_text_file_name(text_file_name || "#{@short_name}.txt")
      validate_account_header(account_code, debit_or_credit)
      @account_code = account_code&.dup&.freeze
      @debit_or_credit = debit_or_credit
      @items = validate_items(items)
      @entries = @items.grep(JournalEntry).freeze
      @expanded_entries = @entries.map { |entry| expand_entry(entry) }.freeze
      freeze
    end

    def general_journal?
      doc_type == 'general_journal'
    end

    # Computes the signed debit/credit AcctAmount postings for an input JournalEntry.
    def expand_entry(entry)
      unless entry.is_a?(JournalEntry)
        raise Error, "Expected JournalEntry, got #{entry.class}."
      end

      if general_journal? && entry.regular?
        raise Error, 'Cannot expand a regular JournalEntry with a general_journal.'
      elsif !general_journal? && entry.general?
        raise Error, 'Cannot expand a general JournalEntry with a regular journal.'
      end

      acct_amounts = if general_journal?
        entry.lines.map do |line|
          AcctAmount.new(date: entry.date, code: line.account_code, amount: line.amount)
        end
      else
        main_amount = (debit_or_credit == :debit) ? -entry.total : entry.total
        other_sign = (debit_or_credit == :debit) ? 1 : -1
        [
          AcctAmount.new(date: entry.date, code: account_code, amount: main_amount),
          *entry.lines.map do |line|
            AcctAmount.new(date: entry.date, code: line.account_code, amount: line.amount * other_sign)
          end,
        ]
      end

      ExpandedEntry.new(entry: entry, doc_short_name: short_name, acct_amounts: acct_amounts)
    end

    def acct_amounts
      expanded_entries.flat_map(&:acct_amounts)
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

    # Legacy serialization methods kept temporarily until Step 5 replaces them.
    def to_h
      {
        title:           title,
        account_code:    account_code,
        debit_or_credit: debit_or_credit,
        doc_type:        doc_type,
        entries:         entries,
      }
    end

    def to_json(*) = to_h.to_json(*)
    def to_yaml = to_h.to_yaml

    def ==(other)
      other.is_a?(Journal) &&
        doc_type        == other.doc_type        &&
        text_file_name  == other.text_file_name  &&
        title           == other.title           &&
        short_name      == other.short_name      &&
        account_code    == other.account_code    &&
        debit_or_credit == other.debit_or_credit &&
        items           == other.items
    end
    alias eql? ==

    def hash
      [self.class, doc_type, text_file_name, title, short_name, account_code, debit_or_credit, items].hash
    end

    private def validate_doc_type(value)
      unless DOC_TYPES.include?(value)
        raise Error, "Invalid journal doc_type #{value.inspect}. Must be one of: #{DOC_TYPES.join(', ')}."
      end
    end

    private def validate_single_line_string(value, field_name)
      unless value.is_a?(String) && !value.strip.empty? && !/[\r\n]/.match?(value)
        raise Error, "Journal #{field_name} must be a non-empty single-line String."
      end

      value.dup.freeze
    end

    private def validate_short_name(value)
      unless value.is_a?(String) && PERMITTED_SHORT_NAME_REGEX.match?(value)
        raise Error, "Journal short_name #{value.inspect} must start with a word character and contain " \
          'only letters, digits, underscores, hyphens, and periods.'
      end

      value.dup.freeze
    end

    private def validate_account_header(code, side)
      if general_journal?
        unless code.nil?
          raise Error, "General journal cannot have an account_code (#{code.inspect})."
        end
        unless side.nil?
          raise Error, "General journal cannot have a debit_or_credit (#{side.inspect})."
        end
      else
        unless code.is_a?(String) && !code.empty? && /\A\S+\z/.match?(code)
          raise Error, "Regular journal requires a non-empty account_code (got #{code.inspect})."
        end
        unless VALID_DEBIT_OR_CREDIT.include?(side)
          raise Error, "Regular journal debit_or_credit #{side.inspect} must be :debit or :credit."
        end
      end
    end

    private def validate_items(value)
      unless value.is_a?(Array) && value.all? { |item| item.is_a?(JournalEntry) || item.is_a?(TextBlock) }
        raise Error, 'Journal items must be an Array of JournalEntry or TextBlock.'
      end

      value.grep(JournalEntry).each do |entry|
        if general_journal? && entry.regular?
          raise Error, 'General journal entry cannot have a total.'
        elsif !general_journal? && entry.general?
          raise Error, 'Regular journal entry must have a total.'
        end
      end

      value.dup.freeze
    end
  end
end
