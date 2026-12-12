# frozen_string_literal: true

require 'forwardable'

module RockBooks
  class ReportContext
    extend Forwardable

    attr_reader :book_set, :report_time

    def_delegator :book_set, :all_entries
    def_delegator :book_set, :all_entries_by_amount
    def_delegator :book_set, :chart_of_accounts
    def_delegator :book_set, :extra_output_line
    def_delegator :book_set, :journals

    # report_time is the generation time shown in every report made with this context. It defaults to the
    # time the context was created; the sample report regeneration script passes a fixed time instead.
    def initialize(book_set, report_time: Time.now)
      @book_set = book_set
      @report_time = report_time
    end

    def page_width
      80
    end

    def entity
      chart_of_accounts.entity
    end
  end
end
