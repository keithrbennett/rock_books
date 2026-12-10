# frozen_string_literal: true

require_relative '../../constants'
require_relative '../../version'
require_relative '../../errors/error'
require_relative '../../types/account_type'
require_relative '../../documents/journal_entry'
require_relative 'erb_helper'

module RockBooks
  module TextReportHelper
    SHORT_NAME_MAX_LENGTH = 16

    SHORT_NAME_FORMAT_STRING = "%#{SHORT_NAME_MAX_LENGTH}.#{SHORT_NAME_MAX_LENGTH}s".freeze


    def page_width
      context.page_width || 80
    end

    def account_code_format
      @account_code_format ||= "%#{max_account_code_length}.#{max_account_code_length}s"
    end

    def account_code_name_type_string(account)
      "#{account.code} -- #{account.name}  (#{account.type.to_s.capitalize})"
    end

    def account_code_name_type_string_for_code(account_code)
      account = context.chart_of_accounts.account_for_code(account_code)
      raise Error, "Account for code #{account_code} not found" unless account

      account_code_name_type_string(account)
    end

    # e.g. "    117.70     tr.mileage  Travel - Mileage Allowance"
    def format_acct_amount(acct_amount)
      format('%s  %s  %s',
        format('%9s', RockBooks.format_amount(acct_amount.amount)),
        format(account_code_format, acct_amount.code),
        context.chart_of_accounts.name_for_code(acct_amount.code))
    end

    def banner_line
      @banner_line ||= '-' * page_width
    end

    def center(string)
      indent = [(page_width - string.length) / 2, 0].max
      (' ' * indent) + string
    end

    def max_account_code_length
      @max_account_code_length ||= context.chart_of_accounts.max_account_code_length
    end

    def total_with_ok_or_discrepancy(amount)
      status_message = amount.zero? ? '(Ok)' : '(Discrepancy)'
      line_item(amount, status_message)
    end

    def format_multidoc_entry(entry)
      acct_amounts = entry.acct_amounts

      # "2017-10-29  hsbc_visa":
      output = entry.date.to_s << '  ' << (SHORT_NAME_FORMAT_STRING % entry.doc_short_name) << '  '

      indent = ' ' * output.length

      output << format_acct_amount(acct_amounts.first) << "\n"

      acct_amounts[1..].each do |acct_amount|
        output << indent << format_acct_amount(acct_amount) << "\n"
      end

      if entry.description && !entry.description.empty?
        output << entry.description
      end

      output
    end

    def line_item_format_string
      @line_item_format_string ||= "%12s   %-#{context.chart_of_accounts.max_account_code_length}s   %s"
    end

    # e.g. "     1550.00   ck   Checking"
    def line_item(amount, code = '', name = '')
      format(line_item_format_string, RockBooks.format_amount(amount), code, name)
    end

    # :asset => "Assets\n------"
    def section_heading(section_type)
      title = AccountType.symbol_to_type(section_type).plural_name
      "\n\n" + title + "\n" + ('-' * title.length)
    end

    def acct_name(code)
      context.chart_of_accounts.name_for_code(code)
    end

    def start_date
      context.chart_of_accounts.start_date
    end

    def end_date
      context.chart_of_accounts.end_date
    end

    # e.g. "Generated at 2021-01-09 18:22:18 by RockBooks version 0.7.1"
    def generation_info_display_string
      now = context.report_time
      timestamp = now.utc? ? now.to_s : "#{now} (#{now.utc})"
      center("Generated at #{timestamp}") + "\n" + center("by RockBooks version #{RockBooks::VERSION}")
    end

    def template_presentation_context
      {
        accounting_period:                         "#{start_date} to #{end_date}",
        banner_line:                               banner_line,
        end_date:                                  end_date,
        entity:                                    context.entity,
        extra_output_line:                         context.extra_output_line,
        fn_acct_name:                              method(:acct_name),
        fn_account_code_name_type_string_for_code: method(:account_code_name_type_string_for_code),
        fn_center:                                 method(:center),
        fn_erb_render_binding:                     ErbHelper.method(:render_binding),
        fn_erb_render_hashes:                      ErbHelper.method(:render_hashes),
        fn_format_amount:                          RockBooks.method(:format_amount),
        fn_format_multidoc_entry:                  method(:format_multidoc_entry),
        fn_line_item:                              method(:line_item),
        fn_section_heading:                        method(:section_heading),
        fn_total_with_ok_or_discrepancy:           method(:total_with_ok_or_discrepancy),
        generated:                                 generation_info_display_string,
        short_name_format_string:                  SHORT_NAME_FORMAT_STRING,
        start_date:                                start_date,
      }
    end
  end
end
