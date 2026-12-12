# frozen_string_literal: true

require 'date'
require 'stringio'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../errors/error'
require_relative '../errors/date_range_error'

module RockBooks
  class ChartOfAccounts
    REQUIRED_FIELDS = %i[doc_type title accounts entity start_date end_date].freeze
    REQUIRED_FIELDS.each { |field| attr_reader(field) }


    def self.from_file(filespec)
      new(File.readlines(filespec).map(&:chomp), filespec: filespec)
    end

    def self.from_string(string)
      new(string.split("\n"))
    end

    def initialize(input_lines, filespec: nil)
      @filespec = filespec
      @accounts = []
      @account_line_nums = {}
      parse_lines(input_lines)
      # Each account (and its code and name strings) is frozen as it is parsed,
      # and the lookup hash is built from the finished, frozen list, so the list
      # and the hash cannot disagree.
      @accounts.freeze
      @accounts_by_code = @accounts.to_h { |account| [account.code, account] }.freeze
      check_for_missing_fields
    end

    private def check_for_missing_fields
      missing_fields = REQUIRED_FIELDS.select do |field|
        value = instance_variable_get("@#{field}")
        value.nil? || (value.respond_to?(:empty?) && value.empty?)
      end

      unless missing_fields.empty?
        file_fragment = @filespec ? " in '#{@filespec}'" : ''
        raise Error, "Chart of accounts#{file_fragment} lacks required fields: #{missing_fields.join(', ')}"
      end
    end

    private def parse_lines(input_lines)
      input_lines.each_with_index do |line, line_num|
        parse_line(line, line_num + 1)
      rescue RockBooks::Error
        raise
      rescue
        file_message_fragment = (@filespec ? " in file '#{@filespec}'" : '')
        $stderr.puts "Error parsing chart of accounts#{file_message_fragment}. " \
          "Bad line is line ##{line_num + 1}, text is:\n#{line}\n\n"
        raise
      end
    end

    private def parse_date(date_string, line_num = nil)
      Date.iso8601(date_string)
    rescue Date::Error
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
        @doc_type = stripped.split(/^@doc_type:/, 2).last.strip
      when /^@entity:/
        @entity = stripped.split(/^@entity:/, 2).last.strip
      when /^@title:/
        @title = stripped.split(/^@title:/, 2).last.strip
      when /^@start_date:/
        @start_date = parse_date(stripped.split(/^@start_date:/, 2).last.strip, line_num)
      when /^@end_date:/
        @end_date = parse_date(stripped.split(/^@end_date:/, 2).last.strip, line_num)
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
          account_type = AccountType.letter_to_type(account_type_token)
          accounts << Account.new(code.freeze, account_type.symbol, name.freeze).freeze
          @account_line_nums[code] = line_num
        rescue Error => e
          raise Error, "#{e.message}#{file_fragment}#{location}"
        end
      end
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

    def included_in_period?(date)
      (start_date..end_date).include?(date)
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
      doc_type == other.doc_type &&
        title      == other.title      &&
        accounts   == other.accounts   &&
        entity     == other.entity     &&
        start_date == other.start_date &&
        end_date   == other.end_date
    end
  end
end
