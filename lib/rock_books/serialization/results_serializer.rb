# frozen_string_literal: true

require 'stringio'
require 'time'

# Require Serializer first so its `json >= 2.8` activation shim runs before `require 'json'`.
require_relative 'serializer'
require 'json'
require 'yaml'

require_relative '../constants'
require_relative '../documents/book_set'
require_relative '../errors/error'
require_relative '../reports/data/bs_is_data'
require_relative '../reports/report_context'
require_relative '../validation/book_set_validator'

module RockBooks
  module Serialization
    # Serializes a BookSet plus its computed accounting results into canonical
    # `"content": "results"` string-keyed Hashes, pretty-printed JSON, and safe YAML.
    #
    # Inputs are embedded in pure `'data'` shape (`accounts` / `entries`, no TextBlocks
    # or `text_file_name`). Every `by_account` map is ordered in chart-of-accounts order,
    # `expanded_entries` is in journal/entry order, and `receipts` is included only when
    # `receipts_data` is explicitly provided (nil always omits `results.receipts`).
    class ResultsSerializer
      CONTENT_KIND = 'results'

      class << self
        # Serializes a BookSet and its computed results to a canonical string-keyed Hash.
        #
        # @param book_set [RockBooks::BookSet] validated upfront via BookSetValidator
        # @param context [RockBooks::ReportContext, nil] defaults to ReportContext.new(book_set)
        # @param bs_is_data [RockBooks::BsIsData, nil] defaults to BsIsData.new(context)
        # @param receipts_data [Hash, nil] when nil, `results.receipts` is omitted
        def to_h(book_set, context: nil, bs_is_data: nil, receipts_data: nil)
          validate_book_set(book_set)
          effective_context = resolve_context(book_set, context)
          effective_bs_is = resolve_bs_is_data(book_set, effective_context, bs_is_data)

          {
            'rockbooks_format_version' => FORMAT_VERSION,
            'content'                  => CONTENT_KIND.dup,
            'chart_of_accounts'        => Serializer.chart_of_accounts_to_h(
              book_set.chart_of_accounts, content: 'data'
            ),
            'journals'                 => book_set.journals.map do |journal|
              Serializer.journal_to_h(journal, content: 'data')
            end,
            'results'                  => build_results(
              book_set, effective_context, effective_bs_is, receipts_data
            ),
          }
        end

        def to_json(book_set, context: nil, bs_is_data: nil, receipts_data: nil)
          Serializer.check_json_version!
          hash = to_h(
            book_set, context: context, bs_is_data: bs_is_data, receipts_data: receipts_data
          )
          "#{JSON.pretty_generate(hash)}\n"
        end

        def to_yaml(book_set, context: nil, bs_is_data: nil, receipts_data: nil)
          hash = to_h(
            book_set, context: context, bs_is_data: bs_is_data, receipts_data: receipts_data
          )
          YAML.dump(hash, line_width: -1)
        end

        # Serializes from a ReportRun (calls run.receipts_data, so run.run_options must
        # either set do_receipts: false or configure receipt_dir).
        def from_run(run)
          unless run.respond_to?(:book_set) && run.respond_to?(:context) &&
              run.respond_to?(:bs_is_data) && run.respond_to?(:receipts_data)
            raise Error, "Expected ReportRun, got #{run.class}."
          end

          to_h(
            run.book_set,
            context:       run.context,
            bs_is_data:    run.bs_is_data,
            receipts_data: run.receipts_data
          )
        end

        def run_to_json(run)
          Serializer.check_json_version!
          "#{JSON.pretty_generate(from_run(run))}\n"
        end

        def run_to_yaml(run)
          YAML.dump(from_run(run), line_width: -1)
        end

        private def validate_book_set(book_set)
          unless book_set.is_a?(BookSet)
            raise Error, "Expected BookSet, got #{book_set.class}."
          end

          Validation::BookSetValidator.validate_book_set(book_set, stderr: StringIO.new)
        end

        private def resolve_context(book_set, context)
          return ReportContext.new(book_set) if context.nil?

          unless context.is_a?(ReportContext)
            raise Error, "Expected ReportContext, got #{context.class}."
          end

          unless context.book_set == book_set
            raise Error, 'ReportContext does not belong to the given BookSet.'
          end

          context
        end

        private def resolve_bs_is_data(book_set, context, bs_is_data)
          return BsIsData.new(context) if bs_is_data.nil?

          unless bs_is_data.is_a?(BsIsData)
            raise Error, "Expected BsIsData, got #{bs_is_data.class}."
          end

          unless bs_is_data.context.book_set == book_set
            raise Error, 'BsIsData does not belong to the given BookSet.'
          end

          bs_is_data
        end

        private def build_results(book_set, context, bs_is_data, receipts_data)
          chart = book_set.chart_of_accounts
          results = {
            'generated_at'      => format_timestamp(context.report_time),
            'rockbooks_version' => context.version.to_s.dup,
            'expanded_entries'  => build_expanded_entries(book_set),
            'account_totals'    => build_totals_block(bs_is_data.journals_acct_totals, chart),
            'journal_totals'    => build_journal_totals(book_set, chart),
            'income_statement'  => build_income_statement(bs_is_data.inc_stat_data, chart),
            'balance_sheet'     => build_balance_sheet(bs_is_data.bal_sheet_data, chart),
          }
          results['receipts'] = build_receipts(receipts_data) unless receipts_data.nil?
          results
        end

        private def format_timestamp(report_time)
          unless report_time.respond_to?(:getutc)
            raise Error, "ReportContext report_time must be a Time, got #{report_time.class}."
          end

          report_time.getutc.iso8601
        end

        private def build_expanded_entries(book_set)
          entries = []
          book_set.journals.each do |journal|
            journal.expanded_entries.each_with_index do |expanded, idx|
              entries << {
                'journal_short_name' => journal.short_name.dup,
                'entry_index'        => idx,
                'date'               => expanded.date.iso8601,
                'acct_amounts'       => expanded.acct_amounts.map do |aa|
                  {
                    'account_code' => aa.code.dup,
                    'amount'       => format_canonical_amount(aa.amount),
                  }
                end,
              }
            end
          end
          entries
        end

        private def build_totals_block(totals_hash, chart)
          {
            'by_account'  => chart_ordered_totals(totals_hash, chart),
            'grand_total' => format_canonical_amount(totals_hash.values.sum(ZERO)),
          }
        end

        private def build_journal_totals(book_set, chart)
          book_set.journals.to_h do |journal|
            [journal.short_name.dup, build_totals_block(journal.totals_by_account, chart)]
          end
        end

        private def build_income_statement(inc_stat, chart)
          sections = inc_stat[:sections]
          {
            'start_date' => inc_stat[:start_date].iso8601,
            'end_date'   => inc_stat[:end_date].iso8601,
            'income'     => build_statement_section(sections[:income], chart),
            'expense'    => build_statement_section(sections[:expense], chart),
            'net_income' => format_canonical_amount(inc_stat[:net_income]),
          }
        end

        private def build_balance_sheet(bal_sheet, chart)
          sections = bal_sheet[:sections]
          equity = sections[:equity]
          {
            'end_date'    => bal_sheet[:end_date].iso8601,
            'asset'       => build_statement_section(sections[:asset], chart),
            'liability'   => build_statement_section(sections[:liability], chart),
            'equity'      => {
              'by_account'                       => chart_ordered_totals(equity[:acct_totals], chart),
              'current_period_retained_earnings' => format_canonical_amount(
                equity[:current_period_retained_earnings]
              ),
              'total'                            => format_canonical_amount(equity[:total]),
            },
            'grand_total' => format_canonical_amount(bal_sheet[:grand_total]),
          }
        end

        private def build_statement_section(section, chart)
          {
            'by_account' => chart_ordered_totals(section[:acct_totals], chart),
            'total'      => format_canonical_amount(section[:total]),
          }
        end

        private def build_receipts(receipts_data)
          unless receipts_data.is_a?(Hash) &&
              %i[missing existing unused].all? { |k| receipts_data[k].is_a?(Array) }
            raise Error, 'receipts_data must be a Hash with :missing, :existing, and :unused Arrays.'
          end

          unused = receipts_data[:unused].map do |path|
            unless path.is_a?(String) && !path.empty?
              raise Error, "Invalid unused receipt path #{path.inspect}: expected a non-empty String."
            end

            path.dup
          end

          {
            'missing'  => receipts_data[:missing].map { |item| receipt_ref_to_h(item) },
            'existing' => receipts_data[:existing].map { |item| receipt_ref_to_h(item) },
            'unused'   => unused,
          }
        end

        private def receipt_ref_to_h(item)
          unless item.is_a?(Hash)
            raise Error, "Invalid receipt entry #{item.inspect}: expected a Hash."
          end

          receipt = item[:receipt]
          journal = item[:journal]
          unless receipt.is_a?(String) && !receipt.empty? && journal.is_a?(String) && !journal.empty?
            raise Error, "Invalid receipt entry #{item.inspect}: " \
              'expected non-empty String values for :receipt and :journal.'
          end

          {
            'receipt' => receipt.dup,
            'journal' => journal.dup,
          }
        end

        private def chart_ordered_totals(totals_hash, chart)
          chart.accounts.each_with_object({}) do |account, ordered|
            next unless totals_hash.key?(account.code)

            ordered[account.code.dup] = format_canonical_amount(totals_hash[account.code])
          end
        end

        private def format_canonical_amount(amount)
          decimal = RockBooks.to_decimal(amount)
          RockBooks.format_amount(decimal.zero? ? ZERO : decimal)
        end
      end
    end
  end
end
