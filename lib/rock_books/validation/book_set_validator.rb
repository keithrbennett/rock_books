# frozen_string_literal: true

require_relative '../errors/date_range_error'
require_relative '../errors/error'
require_relative '../errors/error_collector'

module RockBooks
  module Validation
    # Shared cross-document validator used by both text loading (BookSetLoader) and
    # JSON/YAML loading (DataLoader).
    module BookSetValidator
      RESERVED_SHORT_NAMES = %w[
        index
        balance_sheet
        income_statement
        chart_of_accounts
        receipts
        all_txns_by_acct
        all_txns_by_amount
        all_txns_by_date
      ].freeze

      # Validates cross-journal uniqueness and reserved names, plus unique text_file_name
      # across the chart of accounts and all journals. Accepts either Journal instances or
      # JournalParser::ParseResult objects so error collection works even when individual
      # journals had parse errors.
      module_function def validate_book_set_names(journals:, chart_text_file_name: nil, error_collector: nil)
        collector = error_collector || ErrorCollector.new
        seen_short_names = {}
        seen_file_names = {}
        if chart_text_file_name
          seen_file_names[chart_text_file_name.downcase] = chart_text_file_name
        end

        journals.each do |journal|
          collector.collect { validate_short_name(journal, seen_short_names) }
          collector.collect { validate_text_file_name(journal, seen_file_names) }
        end

        collector.raise_if_any unless error_collector
      end

      module_function def validate_short_name(journal, seen_short_names)
        return if journal.respond_to?(:short_name_rejected?) && journal.short_name_rejected?
        return if journal.short_name.nil? || journal.short_name.empty?

        filespec = journal.respond_to?(:filespec) ? journal.filespec : nil
        file_info = filespec ? " (#{filespec})" : ''
        normalized = journal.short_name.downcase

        if RESERVED_SHORT_NAMES.include?(normalized)
          raise Error, "Journal @short_name '#{journal.short_name}'#{file_info} " \
            'conflicts with a built-in report name.'
        end

        if seen_short_names.key?(normalized)
          first_file = seen_short_names[normalized]
          conflict_info = [first_file, filespec].compact.join(' and ')
          suffix = conflict_info.empty? ? '' : " (#{conflict_info})"
          raise Error, "Duplicate journal @short_name '#{journal.short_name}' found#{suffix}."
        end

        seen_short_names[normalized] = filespec
      end

      module_function def validate_text_file_name(journal, seen_file_names)
        name = journal.text_file_name
        return if name.nil? || name.empty?

        normalized = name.downcase
        if seen_file_names.key?(normalized)
          raise Error, "Duplicate document text_file_name '#{name}' " \
            "(conflicts with '#{seen_file_names[normalized]}')."
        end

        seen_file_names[normalized] = name
      end

      # Validates a complete BookSet's cross-document invariants (used by JSON/YAML loading
      # and programmatic validation): unique names, account membership, date period, and
      # own-account warnings.
      module_function def validate_book_set(book_set, error_collector: nil, stderr: $stderr)
        collector = error_collector || ErrorCollector.new
        chart = book_set.chart_of_accounts

        validate_book_set_names(
          journals:             book_set.journals,
          chart_text_file_name: chart.text_file_name,
          error_collector:      collector
        )

        book_set.journals.each_with_index do |journal, j_idx|
          validate_journal_against_chart(journal, chart, j_idx, collector, stderr: stderr)
        end

        collector.raise_if_any unless error_collector
      end

      module_function def validate_journal_against_chart(journal, chart, j_idx, collector, stderr: $stderr)
        if !journal.general_journal? && !chart.include?(journal.account_code)
          collector.add(Error.new(
            unknown_account_message(journal.account_code, "journals[#{j_idx}].account_code", chart)
          ))
        end

        journal.entries.each_with_index do |entry, e_idx|
          unless chart.included_in_period?(entry.date)
            collector.add(DateRangeError.new(
              date:         entry.date,
              start_date:   chart.start_date,
              end_date:     chart.end_date,
              extra_string: "journal '#{journal.short_name}', entry ##{e_idx + 1}"
            ))
          end

          entry.lines.each_with_index do |line, l_idx|
            next if chart.include?(line.account_code)

            collector.add(Error.new(
              unknown_account_message(
                line.account_code,
                "journals[#{j_idx}].entries[#{e_idx}].lines[#{l_idx}].account_code",
                chart
              )
            ))
          end

          next if journal.general_journal?
          next unless entry.lines.any? { |line| line.account_code == journal.account_code }

          stderr.puts "Warning: Journal '#{journal.short_name}' entry on #{entry.date} " \
            "references the journal's own account '#{journal.account_code}'; the amounts will net out."
        end
      end

      module_function def unknown_account_message(code, location, chart)
        suggestions = chart.similar_codes(code).first(3)
        hint = suggestions.empty? ? '' : ". Did you mean #{suggestions.map { |s| "'#{s}'" }.join(' or ')}?"
        "Account code '#{code}' at #{location} not found in chart of accounts#{hint}"
      end
    end
  end
end
