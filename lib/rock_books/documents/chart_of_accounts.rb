# frozen_string_literal: true

require 'date'
require 'stringio'
require_relative '../constants'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../types/text_block'
require_relative '../errors/error'

module RockBooks
  # Immutable canonical model of a chart of accounts.
  # Holds header fields, text_file_name, and ordered Account/TextBlock items.
  class ChartOfAccounts
    DOC_TYPE = 'chart_of_accounts'
    DEFAULT_TEXT_FILE_NAME = 'chart-of-accounts.txt'
    REQUIRED_FIELDS = %i[doc_type title accounts entity start_date end_date].freeze

    attr_reader :doc_type, :text_file_name, :title, :entity, :start_date, :end_date, :items, :accounts,
      :max_account_code_length

    def self.from_file(filespec)
      require_relative '../text/chart_of_accounts_parser'
      Text::ChartOfAccountsParser.parse_file(filespec)
    end

    def self.from_string(string)
      require_relative '../text/chart_of_accounts_parser'
      Text::ChartOfAccountsParser.parse_string(string)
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

    def declared?(candidate_code)
      include?(candidate_code)
    end

    def listed?(candidate_code)
      include?(candidate_code)
    end

    def numeric_codes?
      @accounts_by_code.keys.any?(/\A\d+\z/)
    end

    def included_in_period?(date)
      (start_date..end_date).cover?(date)
    end

    def report_string
      result = StringIO.new
      result << title << "\n\n" if title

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
      account_for_code(code)&.type
    end

    def name_for_code(code)
      account_for_code(code)&.name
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

    private def check_period
      return unless start_date > end_date

      raise Error, "Chart of accounts has a start date (#{start_date}) " \
        "later than its end date (#{end_date})."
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
  end
end
