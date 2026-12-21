# frozen_string_literal: true

require 'fileutils'
require 'stringio'

require_relative '../constants'
require_relative '../documents/book_set'
require_relative '../documents/chart_of_accounts'
require_relative '../documents/journal'
require_relative '../documents/journal_entry'
require_relative '../errors/error'
require_relative '../helpers/parse_helper'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../types/text_block'
require_relative '../validation/book_set_validator'

module RockBooks
  module Text
    # Writes canonical plain-text (.txt) ChartOfAccounts, Journal, and BookSet
    # documents from the immutable input model.
    #
    # Always writes full ISO YYYY-MM-DD dates (no @date_prefix: directives),
    # canonical header order, full lowercase account type words, exact two-decimal
    # amounts, one-account short form for single-line regular entries, and
    # Receipt: lines after entry descriptions.
    class Writer
      DIRECTIVE_LINE_REGEX = /\A@[A-Za-z_][\w.-]*:/

      class << self
        # Returns a human-readable reason string if a single description line cannot
        # round-trip cleanly through JournalParser, or nil if the line is valid.
        def invalid_description_line_reason(line)
          return 'must be valid UTF-8 without NUL bytes' unless valid_utf8_no_nul?(line)

          stripped = line.strip
          if stripped.empty?
            'cannot be blank'
          elsif /\A\d/.match?(stripped)
            'cannot start with a digit'
          elsif stripped.start_with?('#')
            "cannot start with '#'"
          elsif stripped.start_with?('Receipt:')
            "cannot start with 'Receipt:' (store receipts in the 'receipts' array)"
          elsif DIRECTIVE_LINE_REGEX.match?(stripped) ||
              ParseHelper::MALFORMED_DOC_TYPE_REGEX.match?(stripped) ||
              Journal::MALFORMED_DIRECTIVE_REGEX.match?(stripped)
            'cannot resemble a document directive'
          end
        end

        def valid_utf8_no_nul?(value)
          return false unless value.is_a?(String) && value.valid_encoding?

          utf8 = (value.encoding == Encoding::UTF_8) ? value : value.encode(Encoding::UTF_8)
          !utf8.include?("\0")
        rescue EncodingError
          false
        end

        # Formats a ChartOfAccounts as canonical plain text.
        # When `default_spacing: true`, inserts blank lines and account-type section
        # headings if the chart has no TextBlocks (charts with TextBlocks keep theirs verbatim).
        def format_chart_of_accounts(chart, default_spacing: false)
          unless chart.is_a?(ChartOfAccounts)
            raise Error, "Expected ChartOfAccounts, got #{chart.class}."
          end

          validate_trimmed_single_line(chart.title, 'Chart title')
          validate_trimmed_single_line(chart.entity, 'Chart entity')

          lines = [
            "@doc_type: #{chart.doc_type}\n",
            "@title: #{chart.title}\n",
            "@entity: #{chart.entity}\n",
            "@start_date: #{chart.start_date.iso8601}\n",
            "@end_date: #{chart.end_date.iso8601}\n",
          ]

          code_width = chart.accounts.map { |account| account.code.length }.max || 0

          if default_spacing && chart.items.none?(TextBlock)
            append_accounts_with_default_spacing(lines, chart.accounts, code_width)
          else
            chart.items.each do |item|
              case item
              when TextBlock
                lines << item.text
              when Account
                lines << format_account_line(item, code_width)
              else
                raise Error, "Unexpected chart item #{item.class}."
              end
            end
          end

          lines.join
        end

        # Formats a Journal as canonical plain text.
        # When `default_spacing: true`, inserts a blank line before each entry if the
        # journal has no TextBlocks (journals with TextBlocks keep theirs verbatim).
        def format_journal(journal, default_spacing: false)
          unless journal.is_a?(Journal)
            raise Error, "Expected Journal, got #{journal.class}."
          end

          validate_trimmed_single_line(journal.title, "Journal '#{journal.short_name}' title")

          lines = [
            "@doc_type: #{journal.doc_type}\n",
            "@title: #{journal.title}\n",
            "@short_name: #{journal.short_name}\n",
          ]
          unless journal.general_journal?
            lines << "@account_code: #{journal.account_code}\n"
            lines << "@debit_or_credit: #{journal.debit_or_credit}\n"
          end

          if default_spacing && journal.items.none?(TextBlock)
            journal.entries.each do |entry|
              lines << "\n"
              append_entry_lines(lines, journal, entry)
            end
          else
            journal.items.each do |item|
              case item
              when TextBlock
                lines << item.text
              when JournalEntry
                append_entry_lines(lines, journal, item)
              else
                raise Error, "Unexpected journal item #{item.class}."
              end
            end
          end

          lines.join
        end

        def write_book_set(book_set, output_dir, default_spacing: false)
          unless book_set.is_a?(BookSet)
            raise Error, "Expected BookSet, got #{book_set.class}."
          end

          dir = output_dir.to_s
          if dir.empty?
            raise Error, 'Output directory must be a non-empty path.'
          end

          if book_set.journals.empty?
            raise Error, 'Cannot write a BookSet with no journals.'
          end

          Validation::BookSetValidator.validate_book_set(book_set, stderr: StringIO.new)

          # Validate, format, and UTF-8 encode all documents in memory before writing so
          # validation, formatting, or encoding errors never create or leave partial files.
          files_to_write = [
            [
              File.join(dir, book_set.chart_of_accounts.text_file_name),
              encode_utf8(
                format_chart_of_accounts(book_set.chart_of_accounts, default_spacing: default_spacing)
              ),
            ],
            *book_set.journals.map do |journal|
              [
                File.join(dir, journal.text_file_name),
                encode_utf8(format_journal(journal, default_spacing: default_spacing)),
              ]
            end,
          ]

          FileUtils.mkdir_p(dir)
          files_to_write.map do |path, content|
            File.binwrite(path, content)
            path
          end
        rescue SystemCallError, ArgumentError => e
          raise Error, "Cannot write text files to '#{dir}': #{e.message}"
        end

        private def encode_utf8(content)
          content.encode(Encoding::UTF_8)
        rescue EncodingError => e
          raise Error, "Cannot encode document as UTF-8: #{e.message}"
        end

        private def validate_trimmed_single_line(value, label)
          if valid_utf8_no_nul?(value) && !value.empty? && value == value.strip && !/[\r\n]/.match?(value)
            return
          end

          raise Error, "#{label} cannot round-trip to text " \
            "(must be a non-empty trimmed single-line string): #{value.inspect}."
        end

        private def append_accounts_with_default_spacing(lines, accounts, code_width)
          previous_type = nil
          accounts.each do |account|
            if account.type != previous_type
              heading = AccountType.symbol_to_type(account.type).plural_name
              lines << "\n\n# #{heading}\n\n"
              previous_type = account.type
            end
            lines << format_account_line(account, code_width)
          end
        end

        private def format_account_line(account, code_width)
          validate_trimmed_single_line(account.name, "Account '#{account.code}' name")
          format("%-#{code_width}s  %-9s  %s\n", account.code, account.type.to_s, account.name)
        end

        private def append_entry_lines(lines, journal, entry)
          lines << format_entry_header_line(journal, entry)
          append_entry_description(lines, journal, entry)
          append_entry_receipts(lines, journal, entry)
        end

        private def format_entry_header_line(journal, entry)
          date_str = entry.date.iso8601
          if journal.general_journal?
            pairs = entry.lines.map { |l| "#{l.account_code}  #{RockBooks.format_amount(l.amount)}" }
            "#{date_str}  #{pairs.join('  ')}\n"
          elsif !entry.split?
            line = entry.lines.first
            "#{date_str}  #{RockBooks.format_amount(entry.total)}  #{line.account_code}\n"
          else
            pairs = entry.lines.map { |l| "#{l.account_code}  #{RockBooks.format_amount(l.amount)}" }
            "#{date_str}  #{RockBooks.format_amount(entry.total)}  #{pairs.join('  ')}\n"
          end
        end

        private def append_entry_description(lines, journal, entry)
          return if entry.description.empty?

          unless valid_utf8_no_nul?(entry.description)
            raise Error, "Journal '#{journal.short_name}' entry on #{entry.date} has a description " \
              'that must be valid UTF-8 without NUL bytes.'
          end

          if entry.description.include?("\r") || entry.description.end_with?("\n")
            raise Error, "Journal '#{journal.short_name}' entry on #{entry.date} has a description " \
              'with carriage returns or a trailing newline that cannot round-trip to text.'
          end

          entry.description.split("\n", -1).each do |desc_line|
            reason = invalid_description_line_reason(desc_line)
            if reason
              raise Error, "Journal '#{journal.short_name}' entry on #{entry.date} has a description " \
                "line that cannot round-trip to text (#{reason}): #{desc_line.inspect}."
            end
            lines << "#{desc_line}\n"
          end
        end

        private def append_entry_receipts(lines, journal, entry)
          entry.receipts.each do |receipt|
            validate_trimmed_single_line(
              receipt, "Journal '#{journal.short_name}' entry on #{entry.date} receipt"
            )
            lines << "Receipt: #{receipt}\n"
          end
        end
      end
    end
  end
end
