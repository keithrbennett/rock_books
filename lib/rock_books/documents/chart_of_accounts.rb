# frozen_string_literal: true

require 'date'
require 'stringio'
require_relative '../constants'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../types/text_block'
require_relative '../errors/error'
require_relative '../errors/error_collector'
require_relative '../errors/date_range_error'
require_relative '../helpers/parse_helper'

module RockBooks
  class ChartOfAccounts
    DOC_TYPE = 'chart_of_accounts'
    DEFAULT_TEXT_FILE_NAME = 'chart-of-accounts.txt'
    REQUIRED_FIELDS = %i[doc_type title accounts entity start_date end_date].freeze

    attr_reader :doc_type, :text_file_name, :title, :entity, :start_date, :end_date, :items, :accounts

    def self.from_file(filespec)
      from_lines(ParseHelper.read_lines(filespec), filespec: filespec)
    end

    def self.from_string(string)
      from_lines(string.split("\n"))
    end

    # Temporary text-line parser entry point; Step 3 extracts this into IO::Text::ChartOfAccountsParser.
    def self.from_lines(input_lines, filespec: nil, error_collector: nil)
      chart = allocate
      chart.send(:initialize_from_lines, input_lines, filespec: filespec, error_collector: error_collector)
      chart
    end

    # Canonical immutable model constructor.
    def initialize(title:, entity:, start_date:, end_date:, items:, doc_type: DOC_TYPE, text_file_name: nil)
      validate_doc_type(doc_type)
      @doc_type = doc_type.dup.freeze
      @text_file_name = RockBooks.validate_text_file_name(text_file_name || DEFAULT_TEXT_FILE_NAME)
      @title = validate_single_line_string(title, 'title')
      @entity = validate_single_line_string(entity, 'entity')
      @start_date = validate_date_object(start_date, 'start_date')
      @end_date = validate_date_object(end_date, 'end_date')
      check_period
      @items = validate_items(items)
      @accounts = @items.grep(Account).freeze
      @accounts_by_code = build_accounts_by_code(@accounts)
      @max_account_code_length = @accounts.map { |a| a.code.length }.max
      @rejected_codes = [].freeze
      freeze
    end

    def accounts_of_type(type)
      accounts.select { |account| account.type == type }
    end

    def account_codes_of_type(type)
      accounts_of_type(type).map(&:code)
    end

    def include?(candidate_code)
      @accounts_by_code.key?(candidate_code)
    end

    # Whether to accept the code in a journal. A code whose line in the chart is in error is accepted, so that
    # the error is not reported again for every use of the account. For the same reason, all codes are accepted
    # if the chart has no valid account lines, which is itself an error.
    def declared?(candidate_code)
      accounts.empty? || listed?(candidate_code)
    end

    # Whether the chart has a line for the code, even one in error, with no exception for a chart without accounts.
    def listed?(candidate_code)
      include?(candidate_code) || @rejected_codes.include?(candidate_code)
    end

    # Whether any of the codes, including those of lines in error, is a whole number.
    def numeric_codes?
      (@accounts_by_code.keys + @rejected_codes).any?(/\A\d+\z/)
    end

    # A start or end date that is missing or in error (nil) does not limit the period, nor do dates in the wrong
    # order; those errors are reported for the chart, and not again for every entry.
    def included_in_period?(date)
      period_inverted? || (start_date..end_date).cover?(date)
    end

    def report_string
      result = StringIO.new

      if title
        result << title << "\n\n"
      end

      code_width = @accounts.inject(0) { |width, a| [width, a.code.length].max }
      format_string = "%-#{code_width}s  %-10.10s  %s\n"
      accounts.each { |a| result << format(format_string, a.code, a.type.to_s, a.name) }

      result.string
    end

    def account_for_code(code)
      @accounts_by_code[code]
    end

    # Returns the codes most similar to the passed (presumably misspelled) code, best match first,
    # or an empty array if there are none. DidYouMean is absent if Ruby was run with
    # --disable=did_you_mean.
    def similar_codes(code)
      return [] unless defined?(DidYouMean::SpellChecker)

      DidYouMean::SpellChecker.new(dictionary: @accounts_by_code.keys).correct(code)
    end

    def type_for_code(code)
      found = account_for_code(code)
      found&.type
    end

    def name_for_code(code)
      found = account_for_code(code)
      found&.name
    end

    def max_account_code_length
      @max_account_code_length ||= accounts.map { |a| a.code.length }.max
    end

    def debit_or_credit_for_code(code)
      type = type_for_code(code)
      if %i[asset expense].include?(type)
        :debit
      elsif %i[liability equity income].include?(type)
        :credit
      else
        raise Error, "Unexpected type #{type} for code #{code}."
      end
    end

    def ==(other)
      other.is_a?(ChartOfAccounts) &&
        doc_type       == other.doc_type       &&
        text_file_name == other.text_file_name &&
        title          == other.title          &&
        entity         == other.entity         &&
        start_date     == other.start_date     &&
        end_date       == other.end_date       &&
        items          == other.items
    end
    alias eql? ==

    def hash
      [self.class, doc_type, text_file_name, title, entity, start_date, end_date, items].hash
    end

    private def validate_doc_type(value)
      unless value == DOC_TYPE
        raise Error, "Invalid chart of accounts doc_type #{value.inspect}. Must be '#{DOC_TYPE}'."
      end
    end

    private def validate_single_line_string(value, field_name)
      unless value.is_a?(String) && !value.strip.empty? && !/[\r\n]/.match?(value)
        raise Error, "Chart of accounts #{field_name} must be a non-empty single-line String."
      end

      value.dup.freeze
    end

    private def validate_date_object(value, field_name)
      unless value.is_a?(Date)
        raise Error, "Chart of accounts #{field_name} must be a Date, got #{value.class}."
      end

      value
    end

    private def validate_items(value)
      unless value.is_a?(Array) && value.all? { |item| item.is_a?(Account) || item.is_a?(TextBlock) }
        raise Error, 'Chart of accounts items must be an Array of Account or TextBlock.'
      end

      unless value.any?(Account)
        raise Error, 'Chart of accounts must contain at least one Account.'
      end

      value.dup.freeze
    end

    private def build_accounts_by_code(account_list)
      by_code = {}
      account_list.each do |account|
        if by_code.key?(account.code)
          raise Error, "Duplicate account code '#{account.code}' in chart of accounts."
        end

        by_code[account.code] = account
      end
      by_code.freeze
    end

    # All lines are parsed even if some are in error. If an error_collector is passed, the errors are added to it,
    # and the chart, if there were any, is incomplete and fit only for validating journals;
    # otherwise an error reporting all of them is raised.
    private def initialize_from_lines(input_lines, filespec: nil, error_collector: nil)
      collector = error_collector || ErrorCollector.new
      @filespec = filespec
      @text_file_name = (filespec ? File.basename(filespec) : DEFAULT_TEXT_FILE_NAME).freeze
      @accounts = []
      @account_line_nums = {}
      # What the lines in error would have defined, so that it is not also reported as missing:
      @rejected_codes = []
      @rejected_fields = []
      parse_lines(input_lines, collector)
      @accounts.freeze
      @items = @accounts.dup.freeze
      @accounts_by_code = @accounts.to_h { |account| [account.code, account] }.freeze
      collector.collect { check_for_missing_fields }
      collector.collect { check_period }
      collector.raise_if_any unless error_collector
    end

    private def check_for_missing_fields
      missing_fields = (REQUIRED_FIELDS - @rejected_fields).select do |field|
        value = instance_variable_get("@#{field}")
        value.nil? || (value.respond_to?(:empty?) && value.empty?)
      end

      unless missing_fields.empty?
        file_fragment = @filespec ? " in '#{@filespec}'" : ''
        raise Error, "Chart of accounts#{file_fragment} lacks required fields: #{missing_fields.join(', ')}"
      end
    end

    private def check_period
      return unless period_inverted?

      file_fragment = @filespec ? " in '#{@filespec}'" : ''
      raise Error, "Chart of accounts#{file_fragment} has a start date (#{start_date}) " \
        "later than its end date (#{end_date})."
    end

    private def period_inverted?
      !start_date.nil? && !end_date.nil? && start_date > end_date
    end

    private def parse_lines(input_lines, collector)
      input_lines.each_with_index do |line, line_num|
        collector.collect { parse_line(line, line_num + 1) }
      rescue
        file_message_fragment = (@filespec ? " in file '#{@filespec}'" : '')
        $stderr.puts "Error parsing chart of accounts#{file_message_fragment}. " \
          "Bad line is line ##{line_num + 1}, text is:\n#{line}\n\n"
        raise
      end
    end

    private def parse_date(field, date_string, line_num = nil)
      Date.iso8601(date_string)
    rescue Date::Error
      @rejected_fields << field
      file_fragment = @filespec ? " in '#{@filespec}'" : ''
      location = line_num ? " (line #{line_num})" : ''
      raise Error, "Invalid date '#{date_string}' in chart of accounts#{file_fragment}#{location}. " \
        'Expected YYYY-MM-DD.'
    end

    private def parse_line(line, line_num = nil)
      stripped = line.strip
      file_fragment = @filespec ? " in '#{@filespec}'" : ''
      location = line_num ? " (line #{line_num})" : ''
      case stripped
      when /^@doc_type:/
        candidate = stripped.split(/^@doc_type:/, 2).last.strip
        unless candidate == DOC_TYPE
          @rejected_fields << :doc_type
          raise Error, "Invalid chart of accounts @doc_type value '#{candidate}'" \
            "#{file_fragment}#{location}. Must be '#{DOC_TYPE}'."
        end

        @doc_type = candidate
      when ParseHelper::MALFORMED_DOC_TYPE_REGEX
        @rejected_fields << :doc_type
        raise Error, "Malformed directive '#{stripped}'#{file_fragment}#{location}. " \
          "Must be in the form '@doc_type: value'."
      when /^@entity:/
        @entity = stripped.split(/^@entity:/, 2).last.strip
      when /^@title:/
        @title = stripped.split(/^@title:/, 2).last.strip
      when /^@start_date:/
        @start_date = parse_date(:start_date, stripped.split(/^@start_date:/, 2).last.strip, line_num)
      when /^@end_date:/
        @end_date = parse_date(:end_date, stripped.split(/^@end_date:/, 2).last.strip, line_num)
      when /\A@[A-Za-z_][\w.-]*:/
        raise Error, "Unrecognized directive '#{stripped}'#{file_fragment}#{location}"
      when /^$/
        # ignore empty line
      when /^#/
        # ignore comment line
      else
        # this is an account line in the form: 101 A First National City Bank
        matcher = stripped.match(/^(\S+)\s+(\S+)\s+(.+)$/)
        unless matcher
          reject_account(stripped.split.first)
          raise Error, "Malformed account line in chart of accounts#{file_fragment}#{location}: #{line}"
        end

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
          accounts << Account.new(code, account_type.symbol, name)
          @account_line_nums[code] = line_num
        rescue Error => e
          reject_account(code)
          raise Error, "#{e.message}#{file_fragment}#{location}"
        end
      end
    end

    private def reject_account(code)
      @rejected_codes << code
      @rejected_fields << :accounts
    end
  end
end
