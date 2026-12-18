# frozen_string_literal: true

require 'forwardable'
require_relative '../constants'
require_relative '../version'

module RockBooks
  class ReportContext
    extend Forwardable

    attr_reader :book_set, :extra_output_line, :report_time, :version

    def_delegator :book_set, :all_entries
    def_delegator :book_set, :all_entries_by_amount
    def_delegator :book_set, :chart_of_accounts
    def_delegator :book_set, :journals

    # report_time and version are shown in every report made with this context. They default to
    # Time.now and RockBooks::VERSION; the sample report regeneration script passes fixed values
    # instead so tracked sample reports do not change with every run or release.
    def initialize(book_set, extra_output_line: DEFAULT_EXTRA_LINE_ENABLED,
      report_time: Time.now, version: VERSION)
      @book_set = book_set
      @extra_output_line = extra_output_line
      @report_time = report_time
      @version = version
    end

    def page_width
      80
    end

    def entity
      chart_of_accounts.entity
    end
  end
end
