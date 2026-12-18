# frozen_string_literal: true

require 'date'
require_relative '../documents/chart_of_accounts'
require_relative '../errors/error'
require_relative '../errors/error_collector'
require_relative '../helpers/parse_helper'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../types/text_block'

module RockBooks
  module Text
    # Parses plain-text chart of accounts files into immutable ChartOfAccounts instances.
    # Preserves comments and blank lines as TextBlock items in file order, enforces
    # single-use header-only directives, and retains partial lookup state when collecting
    # errors across an entire book set.
    class ChartOfAccountsParser
      # Lookup view returned alongside the chart when parsing with an ErrorCollector so
      # JournalParser can still validate journals even if the chart itself had errors.
      class Lookup
        attr_reader :accounts, :start_date, :end_date

        def initialize(accounts:, rejected_codes:, start_date:, end_date:, chart_has_errors: false)
          @accounts = accounts.dup.freeze
          @accounts_by_code = @accounts.to_h { |account| [account.code, account] }.freeze
          @rejected_codes = rejected_codes.dup.freeze
          @start_date = start_date
          @end_date = end_date
          @chart_has_errors = chart_has_errors
        end

        def chart_has_errors? = @chart_has_errors

        def include?(code) = @accounts_by_code.key?(code)
        def listed?(code) = include?(code) || @rejected_codes.include?(code)
        def declared?(code) = @accounts.empty? || listed?(code)
        def numeric_codes? = (@accounts_by_code.keys + @rejected_codes).any?(/\A\d+\z/)

        def included_in_period?(date)
          period_inverted? || (start_date..end_date).cover?(date)
        end

        def similar_codes(code)
          return [] unless defined?(DidYouMean::SpellChecker)

          DidYouMean::SpellChecker.new(dictionary: @accounts_by_code.keys).correct(code)
        end

        def debit_or_credit_for_code(code)
          type = @accounts_by_code[code]&.type
          if %i[asset expense].include?(type)
            :debit
          elsif %i[liability equity income].include?(type)
            :credit
          else
            raise Error, "Unexpected type #{type} for code #{code}."
          end
        end

        private def period_inverted?
          !start_date.nil? && !end_date.nil? && start_date > end_date
        end
      end

      ParseResult = Data.define(:chart, :lookup)

      def self.parse_file(filespec, error_collector: nil)
        parse(ParseHelper.read_lines(filespec), filespec: filespec, error_collector: error_collector)
      end

      def self.parse_string(string, filespec: nil, error_collector: nil)
        parse(string.lines(chomp: true), filespec: filespec, error_collector: error_collector)
      end

      # When error_collector is nil, raises any errors and returns the frozen ChartOfAccounts.
      # When error_collector is provided, records errors into it and returns a ParseResult.
      def self.parse(input_lines, filespec: nil, error_collector: nil)
        new(input_lines, filespec: filespec, error_collector: error_collector).parse
      end

      def initialize(input_lines, filespec: nil, error_collector: nil)
        @input_lines = input_lines
        @filespec = filespec
        @external_collector = error_collector
        @collector = error_collector || ErrorCollector.new
        @header_lines = {}
        @items = []
        @accounts = []
        @account_line_nums = {}
        @text_buffer = []
        @account_found = false
        @rejected_codes = []
        @rejected_fields = []
      end

      def parse
        before_error_count = @collector.errors.size
        parse_lines
        flush_text_buffer
        @collector.collect { check_for_missing_fields }
        @collector.collect { check_period }
        @collector.raise_if_any unless @external_collector

        has_errors = @collector.errors.size > before_error_count
        chart = has_errors ? nil : build_chart
        return chart unless @external_collector

        lookup = chart ? Lookup.new(accounts: chart.accounts, rejected_codes: [],
          start_date: chart.start_date, end_date: chart.end_date) : build_lookup
        ParseResult.new(chart: chart, lookup: lookup)
      end

      private def build_chart
        ChartOfAccounts.new(
          doc_type:       @doc_type,
          text_file_name: resolved_text_file_name,
          title:          @title,
          entity:         @entity,
          start_date:     @start_date,
          end_date:       @end_date,
          items:          @items
        )
      end

      private def build_lookup
        Lookup.new(
          accounts:         @accounts,
          rejected_codes:   @rejected_codes,
          start_date:       @start_date,
          end_date:         @end_date,
          chart_has_errors: true
        )
      end

      private def resolved_text_file_name
        return nil unless @filespec

        base = File.basename(@filespec)
        base.end_with?('.txt') && base.length > 4 ? base : nil
      end

      private def file_fragment
        @filespec ? " in '#{@filespec}'" : ''
      end

      private def parse_lines
        @input_lines.each_with_index do |line, index|
          @collector.collect { parse_line(line, index + 1) }
        rescue
          file_message_fragment = (@filespec ? " in file '#{@filespec}'" : '')
          $stderr.puts "Error parsing chart of accounts#{file_message_fragment}. " \
            "Bad line is line ##{index + 1}, text is:\n#{line}\n\n"
          raise
        end
      end

      private def parse_line(line, line_num)
        stripped = line.strip
        location = " (line #{line_num})"

        case stripped
        when /^@doc_type:/
          parse_doc_type(stripped.split(/^@doc_type:/, 2).last.strip, line_num, location)
        when ParseHelper::MALFORMED_DOC_TYPE_REGEX
          @rejected_fields << :doc_type
          @header_lines[:doc_type] ||= line_num
          raise Error, "Malformed directive '#{stripped}'#{file_fragment}#{location}. " \
            "Must be in the form '@doc_type: value'."
        when /^@entity:/
          parse_header_string(:entity, stripped.split(/^@entity:/, 2).last.strip, line_num, location)
        when /^@title:/
          parse_header_string(:title, stripped.split(/^@title:/, 2).last.strip, line_num, location)
        when /^@start_date:/
          parse_header_date(:start_date, stripped.split(/^@start_date:/, 2).last.strip, line_num, location)
        when /^@end_date:/
          parse_header_date(:end_date, stripped.split(/^@end_date:/, 2).last.strip, line_num, location)
        when /\A@[A-Za-z_][\w.-]*:/
          raise Error, "Unrecognized directive '#{stripped}'#{file_fragment}#{location}"
        when /^$/
          @text_buffer << ''
        when /^#/
          @text_buffer << line
        else
          parse_account_line(line, stripped, line_num, location)
        end
      end

      private def parse_doc_type(candidate, line_num, location)
        errors = ErrorCollector.new
        collect_header_placement_and_uniqueness(:doc_type, line_num, location, errors)
        unless candidate == ChartOfAccounts::DOC_TYPE
          @rejected_fields << :doc_type
          errors.add(Error.new("Invalid chart of accounts @doc_type value '#{candidate}'" \
            "#{file_fragment}#{location}. Must be '#{ChartOfAccounts::DOC_TYPE}'."))
        end

        @doc_type ||= candidate if candidate == ChartOfAccounts::DOC_TYPE && !@account_found
        errors.raise_if_any
      end

      private def parse_header_string(field, value, line_num, location)
        errors = ErrorCollector.new
        collect_header_placement_and_uniqueness(field, line_num, location, errors)
        ivar = "@#{field}"
        if value.empty?
          @rejected_fields << field if errors.errors.any?
        elsif instance_variable_get(ivar).nil? && !@account_found
          instance_variable_set(ivar, value)
        end
        errors.raise_if_any
      end

      private def parse_header_date(field, date_string, line_num, location)
        errors = ErrorCollector.new
        collect_header_placement_and_uniqueness(field, line_num, location, errors)
        parsed = errors.collect { parse_date(field, date_string, line_num) }
        # Retain a valid date even if misplaced so Lookup keeps the period bound for journal checks.
        instance_variable_set("@#{field}", parsed) if parsed && instance_variable_get("@#{field}").nil?
        errors.raise_if_any
      end

      private def collect_header_placement_and_uniqueness(field, line_num, location, errors)
        if @account_found
          @rejected_fields << field
          errors.add(Error.new("@#{field} directive must appear before any accounts" \
            "#{file_fragment}#{location}."))
        end
        if @header_lines.key?(field)
          errors.add(Error.new("Duplicate @#{field} directive#{file_fragment}#{location}; " \
            "first defined on line #{@header_lines[field]}."))
        else
          @header_lines[field] = line_num
        end
      end

      private def parse_account_line(line, stripped, line_num, location)
        flush_text_buffer

        matcher = stripped.match(/^(\S+)\s+(\S+)\s+(.+)$/)
        unless matcher
          reject_account(stripped.split.first)
          raise Error, "Malformed account line in chart of accounts#{file_fragment}#{location}: #{line}"
        end

        @account_found = true

        code = matcher[1]
        account_type_token = matcher[2]
        name = matcher[3]
        if @account_line_nums.key?(code)
          first_line_num = @account_line_nums[code]
          first_location = first_line_num ? "; first defined on line #{first_line_num}" : ''
          raise Error, "Duplicate account code '#{code}' in chart of accounts" \
            "#{file_fragment}#{location}#{first_location}"
        end

        begin
          account_type = AccountType.parse(account_type_token)
          account = Account.new(code, account_type.symbol, name)
          @accounts << account
          @items << account
          @account_line_nums[code] = line_num
        rescue Error => e
          reject_account(code)
          raise Error, "#{e.message}#{file_fragment}#{location}"
        end
      end

      private def flush_text_buffer
        return if @text_buffer.empty?

        @items << TextBlock.from_lines(@text_buffer)
        @text_buffer.clear
      end

      private def parse_date(field, date_string, line_num)
        Date.iso8601(date_string)
      rescue Date::Error
        @rejected_fields << field
        raise Error, "Invalid date '#{date_string}' in chart of accounts#{file_fragment} " \
          "(line #{line_num}). Expected YYYY-MM-DD."
      end

      private def reject_account(code)
        @rejected_codes << code
        @rejected_fields << :accounts
      end

      private def check_for_missing_fields
        missing_fields = (ChartOfAccounts::REQUIRED_FIELDS - @rejected_fields).select do |field|
          value = instance_variable_get("@#{field}")
          value.nil? || (value.respond_to?(:empty?) && value.empty?)
        end

        unless missing_fields.empty?
          raise Error,
            "Chart of accounts#{file_fragment} lacks required fields: #{missing_fields.join(', ')}"
        end
      end

      private def check_period
        return if @rejected_fields.include?(:start_date) || @rejected_fields.include?(:end_date)
        return if @start_date.nil? || @end_date.nil? || @start_date <= @end_date

        raise Error, "Chart of accounts#{file_fragment} has a start date (#{@start_date}) " \
          "later than its end date (#{@end_date})."
      end
    end
  end
end
