# frozen_string_literal: true

require_relative '../../constants'
require_relative 'bs_is_section_data'
require_relative '../../filters/journal_entry_filters'
require_relative '../../documents/journal_entry'
require_relative '../report_context'

module RockBooks
  class BsIsData
    attr_reader :journals_acct_totals, :context, :start_date, :end_date, :totals

    def initialize(context)
      @context = context
      @start_date = context.chart_of_accounts.start_date
      @end_date = context.chart_of_accounts.end_date
      filter = JournalEntryFilters.date_on_or_before(end_date)
      entries = context.all_entries.select { |entry| filter.(entry) }
      acct_amounts = JournalEntry.entries_acct_amounts(entries)
      # Frozen because the memoized section data is derived from it.
      @journals_acct_totals = AcctAmount.aggregate_amounts_by_account(acct_amounts).freeze
    end

    def section_data(type)
      @section_data ||= {}
      # Frozen because the cached hashes are shared by every caller.
      @section_data[type] ||= begin
        data = BsIsSectionData.new(
          type: type, context: context, journals_acct_totals: journals_acct_totals
        ).fetch
        data[:acct_totals].freeze
        data.freeze
      end
    end

    def grand_total(sections)
      sections[:asset][:total] - sections[:liability][:total] - sections[:equity][:total]
    end

    def net_income
      section_data(:income)[:total] - section_data(:expense)[:total]
    end

    # The equity section, plus the reporting period's net income as a tentative addition to
    # retained earnings, since the income and expense accounts have not been closed out.
    def equity_section_data
      data = section_data(:equity)
      current_period_retained_earnings = net_income
      data.merge(
        current_period_retained_earnings: current_period_retained_earnings,
        total:                            data[:total] + current_period_retained_earnings
      ).freeze
    end

    def bal_sheet_data
      sections = {
        asset:     section_data(:asset),
        liability: section_data(:liability),
        equity:    equity_section_data,
      }
      {
        end_date:    end_date,
        entity:      context.entity,
        sections:    sections,
        grand_total: grand_total(sections),
      }
    end

    def inc_stat_data
      income_section_data = section_data(:income)
      expense_section_data = section_data(:expense)
      {
        start_date: start_date,
        end_date:   end_date,
        entity:     context.entity,
        sections:   {
          income:  income_section_data,
          expense: expense_section_data,
        },
        net_income: net_income,
      }
    end
  end
end
