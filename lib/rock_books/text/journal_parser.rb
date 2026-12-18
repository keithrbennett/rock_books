# frozen_string_literal: true

require_relative '../documents/journal'
require_relative '../documents/journal_entry'
require_relative '../errors/account_not_found_error'
require_relative '../errors/error'
require_relative '../errors/error_collector'
require_relative '../errors/missing_account_code_error'
require_relative '../errors/missing_date_prefix_error'
require_relative '../helpers/parse_helper'
require_relative '../types/journal_entry_context'
require_relative '../types/text_block'
require_relative 'entry_line_parser'

module RockBooks
  module Text
    # Parses plain-text journal files into immutable Journal instances.
    # Enforces single-use, header-only directives (except @date_prefix:, which is
    # allowed anywhere and discarded after parsing), preserves comments and blank
    # lines as TextBlock items, and stores Receipt: paths only in entry.receipts.
    class JournalParser
      # Metadata returned alongside the journal when parsing with an ErrorCollector so
      # BookSetValidator can check cross-journal rules even if a journal had parse errors.
      ParseResult = Data.define(:journal, :short_name, :filespec, :text_file_name,
        :short_name_rejected) do
        def short_name_rejected? = short_name_rejected
      end

      def self.parse_file(chart_of_accounts, file, error_collector: nil, stderr: $stderr)
        parse(chart_of_accounts, ParseHelper.read_lines(file), filespec: file,
          error_collector: error_collector, stderr: stderr)
      end

      def self.parse_string(chart_of_accounts, string, filespec: nil, error_collector: nil, stderr: $stderr)
        parse(chart_of_accounts, string.lines(chomp: true), filespec: filespec,
          error_collector: error_collector, stderr: stderr)
      end

      # When error_collector is nil, raises any errors and returns the frozen Journal.
      # When error_collector is provided, records errors into it and returns a ParseResult.
      def self.parse(chart_of_accounts, input_lines, filespec: nil, error_collector: nil, stderr: $stderr)
        new(chart_of_accounts, input_lines, filespec: filespec, error_collector: error_collector,
          stderr: stderr).parse
      end

      attr_reader :chart_of_accounts, :filespec, :doc_type, :title, :short_name,
        :account_code, :debit_or_credit, :date_prefix

      def initialize(chart_of_accounts, input_lines, filespec: nil, error_collector: nil, stderr: $stderr)
        @chart_of_accounts = chart_of_accounts
        @input_lines = input_lines
        @filespec = filespec
        @external_collector = error_collector
        @collector = error_collector || ErrorCollector.new
        @stderr = stderr
        @items = []
        @text_buffer = []
        @pending_entry = nil
        @header_lines = {}
        @date_prefix = ''
        @reported_once = []
        @entry_found = false
      end

      def short_name_rejected? = !!@short_name_rejected
      def title_rejected? = !!@title_rejected
      def account_code_rejected? = !!@account_code_rejected
      def date_prefix_rejected? = !!@date_prefix_rejected

      def parse
        before_error_count = @collector.errors.size
        @input_lines.each_with_index do |line, linenum|
          context = JournalEntryContext.new(self, linenum + 1, line)
          @collector.collect { parse_line(context) }
        end
        flush_pending_entry
        flush_text_buffer
        validate_required_headers
        suppress_chart_consequence = @external_collector &&
          chart_of_accounts.respond_to?(:chart_has_errors?) &&
          chart_of_accounts.chart_has_errors?
        if @collector.errors.size == before_error_count && !general_journal? &&
            @debit_or_credit.nil? && !suppress_chart_consequence
          @collector.add(Error.new("Cannot determine @debit_or_credit for account '#{@account_code}'" \
            "#{file_fragment}."))
        end
        @collector.raise_if_any unless @external_collector

        no_new_errors = @collector.errors.size == before_error_count
        can_build = no_new_errors && (general_journal? || !@debit_or_credit.nil?)
        journal = can_build ? build_journal : nil
        return journal unless @external_collector

        ParseResult.new(
          journal:             journal,
          short_name:          @short_name,
          filespec:            @filespec,
          text_file_name:      journal&.text_file_name || resolved_text_file_name ||
            (@short_name && !@short_name.empty? ? "#{@short_name}.txt" : nil),
          short_name_rejected: short_name_rejected?
        )
      end

      private def build_journal
        Journal.new(
          doc_type:        @doc_type,
          text_file_name:  resolved_text_file_name,
          title:           @title,
          short_name:      @short_name,
          account_code:    general_journal? ? nil : @account_code,
          debit_or_credit: general_journal? ? nil : @debit_or_credit,
          items:           @items
        )
      end

      private def general_journal?
        @doc_type == 'general_journal'
      end

      private def resolved_text_file_name
        return nil unless @filespec

        base = File.basename(@filespec)
        base.end_with?('.txt') && base.length > 4 ? base : nil
      end

      private def file_fragment
        @filespec ? " in '#{@filespec}'" : ''
      end

      private def file_info
        @filespec ? " (#{@filespec})" : ''
      end

      private def validate_required_headers
        @collector.collect { check_doc_type_present }
        @collector.collect { check_short_name_present }
        @collector.collect { check_title_present }
        @collector.collect { check_account_header_consistency }
      end

      private def check_doc_type_present
        return if @doc_type || @doc_type_rejected

        raise Error, "Journal#{file_info} is missing a required @doc_type."
      end

      private def check_short_name_present
        return if short_name_rejected?
        return unless @short_name.nil? || @short_name.empty?

        title_label = (@title.nil? || @title.empty?) ? '(untitled)' : @title
        raise Error, "Journal '#{title_label}'#{file_info} is missing a required @short_name."
      end

      private def check_title_present
        return if title_rejected?
        return unless @title.nil? || @title.empty?

        name_label = (@short_name.nil? || @short_name.empty?) ? '(untitled)' : @short_name
        raise Error, "Journal '#{name_label}'#{file_info} is missing a required @title."
      end

      private def check_account_header_consistency
        return unless @doc_type

        if general_journal?
          errors = ErrorCollector.new
          if @account_code
            errors.add(Error.new("General journal#{file_info} cannot specify @account_code."))
          end
          if @debit_or_credit_explicit
            errors.add(Error.new("General journal#{file_info} cannot specify @debit_or_credit."))
          end
          errors.raise_if_any
        elsif @account_code.nil? && !account_code_rejected? &&
            !@reported_once.include?(MissingAccountCodeError)
          name_label = (@short_name.nil? || @short_name.empty?) ? '(untitled)' : @short_name
          raise Error, "Journal '#{name_label}'#{file_info} is missing a required @account_code."
        end
      end

      private def flush_pending_entry
        return unless @pending_entry

        @items << JournalEntry.new(
          date:        @pending_entry[:date],
          total:       @pending_entry[:total],
          lines:       @pending_entry[:lines],
          description: @pending_entry[:desc_lines].join("\n"),
          receipts:    @pending_entry[:receipts]
        )
        @pending_entry = nil
      end

      private def flush_text_buffer
        return if @text_buffer.empty?

        @items << TextBlock.from_lines(@text_buffer)
        @text_buffer.clear
      end

      private def check_header_placement_and_uniqueness(field, linenum, collector)
        if @entry_found
          collector.add(Error.new("@#{field} directive must appear before any transaction entries" \
            "#{file_fragment} (line #{linenum})."))
        end
        if @header_lines.key?(field)
          collector.add(Error.new("Duplicate @#{field} directive#{file_fragment} (line #{linenum}); " \
            "first defined on line #{@header_lines[field]}."))
        else
          @header_lines[field] = linenum
        end
      end

      private def parse_line(context)
        line = context.line
        stripped = line.strip
        linenum = context.linenum

        case stripped
        when /^@doc_type:/
          parse_doc_type(stripped.split(/^@doc_type:/, 2).last.strip, linenum)
        when ParseHelper::MALFORMED_DOC_TYPE_REGEX
          @doc_type_rejected = true
          @header_lines[:doc_type] ||= linenum
          raise Error, "Malformed directive '#{stripped}'#{file_fragment} " \
            "(line #{linenum}). Must be in the form '@doc_type: value'."
        when /^@account_code:/
          parse_account_code(stripped.split(/^@account_code:/, 2).last.strip, context)
        when /^@title:/
          parse_title(stripped.split(/^@title:/, 2).last.strip, linenum)
        when /^@short_name:/
          parse_short_name(stripped.split(/^@short_name:/, 2).last.strip, linenum)
        when /^@date_prefix:/
          parse_date_prefix(stripped.split(/^@date_prefix:/, 2).last.strip, linenum)
        when /^@debit_or_credit:/
          parse_debit_or_credit(stripped.split(/^@debit_or_credit:/, 2).last.strip, linenum)
        when /\A@[A-Za-z_][\w.-]*:/
          salvage_directive(stripped)
          raise Error, "Unrecognized directive '#{stripped}'#{file_fragment} (line #{linenum})"
        when Journal::MALFORMED_DIRECTIVE_REGEX
          salvage_directive(stripped)
          raise Error, "Malformed directive '#{stripped}'#{file_fragment} " \
            "(line #{linenum}). Must be in the form '@name: value'."
        when /^$/
          @text_buffer << ''
        when /^#/
          @text_buffer << line
        when /^\d/
          parse_entry_line(context)
        else
          parse_description_or_receipt_line(line, stripped, linenum)
        end
      rescue RockBooks::Error
        raise
      rescue
        @stderr.puts "Error occurred parsing:\n#{context}\n\n"
        raise
      end

      private def parse_doc_type(candidate, linenum)
        collector = ErrorCollector.new
        check_header_placement_and_uniqueness(:doc_type, linenum, collector)
        @doc_type_rejected = true if @entry_found
        unless Journal::DOC_TYPES.include?(candidate)
          @doc_type_rejected = true
          collector.add(Error.new("Invalid journal @doc_type value '#{candidate}'#{file_fragment} " \
            "(line #{linenum}). Must be one of: #{Journal::DOC_TYPES.join(', ')}."))
        end

        @doc_type ||= candidate if Journal::DOC_TYPES.include?(candidate) && !@entry_found
        collector.raise_if_any
      end

      private def parse_account_code(candidate, context)
        collector = ErrorCollector.new
        check_header_placement_and_uniqueness(:account_code, context.linenum, collector)
        @account_code_rejected = true if @entry_found
        if candidate.empty? || !/\A\S+\z/.match?(candidate)
          @account_code_rejected = true
          collector.add(Error.new("Invalid @account_code value '#{candidate}'#{file_fragment} " \
            "(line #{context.linenum}). Must be a non-empty account code without whitespace."))
        elsif !chart_of_accounts.declared?(candidate)
          @account_code_rejected = true
          collector.add(AccountNotFoundError.new(candidate, context))
        end

        if @account_code.nil? && !@entry_found && !candidate.empty? && /\A\S+\z/.match?(candidate)
          @account_code = candidate
          if chart_of_accounts.include?(@account_code)
            @debit_or_credit ||= chart_of_accounts.debit_or_credit_for_code(@account_code)
          end
        end

        collector.raise_if_any
      end

      private def parse_title(candidate, linenum)
        collector = ErrorCollector.new
        check_header_placement_and_uniqueness(:title, linenum, collector)
        @title_rejected = true if @entry_found
        if candidate.empty?
          @title_rejected = true if collector.errors.any?
        elsif @title.nil? && !@entry_found
          @title = candidate
        end
        collector.raise_if_any
      end

      private def parse_short_name(candidate, linenum)
        collector = ErrorCollector.new
        check_header_placement_and_uniqueness(:short_name, linenum, collector)
        valid_format = Journal::PERMITTED_SHORT_NAME_REGEX.match?(candidate)
        unless valid_format
          collector.add(Error.new("Journal short_name '#{candidate}'#{file_fragment} " \
            "(line #{linenum}) must start with a word character and contain " \
            'only letters, digits, underscores, hyphens, and periods.'))
        end

        if @short_name.nil?
          @short_name = candidate
          @short_name_rejected = @entry_found || !valid_format
        end

        collector.raise_if_any
      end

      private def parse_date_prefix(value, linenum)
        @date_prefix = value
        @date_prefix_rejected = !Journal::DATE_PREFIX_REGEX.match?(@date_prefix)
        if @date_prefix_rejected
          raise Error, "Invalid @date_prefix value '#{@date_prefix}'#{file_fragment} " \
            "(line #{linenum}). Must be the beginning of a YYYY-MM-DD date, " \
            "including any hyphen before the rest of the date, e.g. '2018-' or '2018-05-'."
        end
      end

      private def parse_debit_or_credit(data, linenum)
        collector = ErrorCollector.new
        check_header_placement_and_uniqueness(:debit_or_credit, linenum, collector)
        sym = data.to_sym
        unless Journal::VALID_DEBIT_OR_CREDIT.include?(sym)
          collector.add(Error.new("Invalid @debit_or_credit value '#{data}'#{file_fragment} " \
            "(line #{linenum}). Must be 'debit' or 'credit'."))
        end

        if Journal::VALID_DEBIT_OR_CREDIT.include?(sym) && !@entry_found && !@debit_or_credit_explicit
          @debit_or_credit = sym
          @debit_or_credit_explicit = true
        end

        collector.raise_if_any
      end

      private def parse_entry_line(context)
        flush_pending_entry
        flush_text_buffer
        @entry_found = true

        parsed = build_entry(context)
        return unless parsed

        @pending_entry = {
          date:       parsed[:date],
          total:      parsed[:total],
          lines:      parsed[:lines],
          desc_lines: [],
          receipts:   [],
        }
      end

      private def parse_description_or_receipt_line(line, stripped, linenum)
        unless @entry_found
          return if @orphan_text_reported

          @orphan_text_reported = true
          raise Error, "Entry for this description cannot be found#{file_fragment} " \
            "(line #{linenum}): #{line}"
        end

        return unless @pending_entry

        if /^Receipt:/.match?(stripped)
          receipt_spec = stripped.split(/^Receipt:/, 2).last.strip
          @pending_entry[:receipts] << receipt_spec unless receipt_spec.empty?
        else
          @pending_entry[:desc_lines] << line
        end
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
        match = Journal::MISSPELLED_DATE_PREFIX_REGEX.match(directive)
        return unless match

        @date_prefix = match[:value]
        @date_prefix_rejected = @date_prefix.empty? || !Journal::DATE_PREFIX_REGEX.match?(@date_prefix)
      end

      private def build_entry(context)
        EntryLineParser.new(context, stderr: @stderr).parse
      rescue Error => e
        collector = ErrorCollector.new
        e.errors.each { |error| collector.add(error) unless @reported_once.include?(error.class) }
        @reported_once |= e.errors.map(&:class) & Journal::ERRORS_REPORTED_ONCE
        collector.raise_if_any
      end
    end
  end
end
