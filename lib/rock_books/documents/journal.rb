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
require_relative '../types/expanded_entry'
require_relative '../types/journal_entry_context'
require_relative '../types/text_block'
require_relative 'journal_entry'
require_relative 'journal_entry_builder'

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

    def self.from_file(chart_of_accounts, file)
      from_lines(chart_of_accounts, ParseHelper.read_lines(file), filespec: file)
    end

    def self.from_string(chart_of_accounts, string)
      from_lines(chart_of_accounts, string.split("\n"))
    end

    # Temporary text-line parser entry point; Step 3 extracts this into IO::Text::JournalParser.
    def self.from_lines(chart_of_accounts, input_lines, filespec: nil, error_collector: nil)
      journal = allocate
      journal.send(:initialize_from_lines, chart_of_accounts, input_lines,
        filespec: filespec, error_collector: error_collector)
      journal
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

    attr_reader :doc_type, :text_file_name, :title, :short_name, :account_code, :debit_or_credit, :items
    # Legacy parse-state accessors kept temporarily during Step 2 for JournalEntryBuilder and BookSetLoader;
    # Step 3 moves these into IO::Text::JournalParser.
    attr_reader :chart_of_accounts, :date_prefix, :filespec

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

    def entries
      @entries ||= items.grep(JournalEntry).freeze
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

    def expanded_entries
      @expanded_entries ||= entries.map { |entry| expand_entry(entry) }.freeze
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

    # Whether the short name, or the directive intended to set it, has been reported as an error,
    # and so needs no more validation. (Removed in Step 3 when parsing moves to Text::JournalParser.)
    def short_name_rejected? = !!@short_name_rejected
    def title_rejected? = !!@title_rejected
    def account_code_rejected? = !!@account_code_rejected
    def date_prefix_rejected? = !!@date_prefix_rejected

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

    # Temporary Step-2 line parser; Step 3 extracts this into IO::Text::JournalParser.
    private def initialize_from_lines(chart_of_accounts, input_lines, filespec: nil, error_collector: nil)
      collector = error_collector || ErrorCollector.new
      @chart_of_accounts = chart_of_accounts
      @filespec = filespec
      @text_file_name = filespec ? File.basename(filespec).freeze : nil
      @items = []
      @date_prefix = ''
      @reported_once = []
      @pending_entry = nil
      input_lines.each_with_index do |line, linenum|
        context = JournalEntryContext.new(self, linenum + 1, line)
        collector.collect { parse_line(context) }
      end
      flush_pending_entry
      @text_file_name ||= (@short_name && !@short_name.empty?) ? "#{@short_name}.txt".freeze : nil
      @items.freeze
      collector.raise_if_any unless error_collector
    end

    private def flush_pending_entry
      return unless @pending_entry

      @items << JournalEntry.new(
        date:        @pending_entry[:date],
        total:       @pending_entry[:total],
        lines:       @pending_entry[:lines],
        description: @pending_entry[:description],
        receipts:    @pending_entry[:receipts]
      )
      @pending_entry = nil
    end

    private def parse_line(journal_entry_context)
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
      when /^\d/
        flush_pending_entry
        @entry_found = true
        entry = build_entry(journal_entry_context)
        if entry
          @pending_entry = {
            date:        entry.date,
            total:       entry.total,
            lines:       entry.lines,
            description: +'',
            receipts:    [],
          }
        end
      else
        unless @entry_found
          return if @orphan_text_reported

          @orphan_text_reported = true
          raise Error, "Entry for this description cannot be found#{file_fragment} " \
            "(line #{journal_entry_context.linenum}): #{line}"
        end

        return unless @pending_entry

        @pending_entry[:description] << line << "\n"

        if /^Receipt:/.match?(stripped)
          receipt_spec = stripped.split(/^Receipt:/, 2).last.strip
          @pending_entry[:receipts] << receipt_spec unless receipt_spec.empty?
        end
      end
    rescue RockBooks::Error
      raise
    rescue
      $stderr.puts "Error occurred parsing:\n#{journal_entry_context}\n\n"
      raise
    end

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

    private def adopt_if_date_prefix(directive)
      match = MISSPELLED_DATE_PREFIX_REGEX.match(directive)
      return unless match

      @date_prefix = match[:value]
      @date_prefix_rejected = @date_prefix.empty? || !DATE_PREFIX_REGEX.match?(@date_prefix)
    end

    private def build_entry(journal_entry_context)
      JournalEntryBuilder.new(journal_entry_context).build
    rescue Error => e
      collector = ErrorCollector.new
      e.errors.each { |error| collector.add(error) unless @reported_once.include?(error.class) }
      @reported_once |= e.errors.map(&:class) & ERRORS_REPORTED_ONCE
      collector.raise_if_any
    end
  end
end
