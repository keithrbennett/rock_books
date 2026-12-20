# frozen_string_literal: true

# Activate a json gem satisfying the gemspec (>= 2.8, < 4) before requiring it outside Bundler,
# so JSON.pretty_generate formats empty arrays inline as `[]` rather than multiline `[\n\n]`.
# simplecov:disable
unless Gem.loaded_specs['json']
  begin
    gem 'json', '>= 2.8', '< 4'
  rescue Gem::LoadError
    # No matching version installed; fall back to Ruby's default json below.
  end
end
# simplecov:enable
require 'json'
require 'yaml'

require_relative '../constants'
require_relative '../errors/error'
require_relative '../types/account'
require_relative '../types/entry_line'
require_relative '../types/text_block'
require_relative '../documents/book_set'
require_relative '../documents/chart_of_accounts'
require_relative '../documents/journal'
require_relative '../documents/journal_entry'

module RockBooks
  module Serialization
    # Serializes a BookSet (or individual ChartOfAccounts / Journal documents) into
    # canonical string-keyed Hashes, pretty-printed JSON, and safe YAML (no Ruby tags).
    #
    # Supports two input content kinds:
    # - 'documents': lossless document representation with text_file_name and items
    #   (mixing bare accounts/entries with TextBlock comments and blank lines).
    # - 'data': pure accounting data only (accounts / entries, no TextBlocks,
    #   no text_file_name).
    class Serializer
      CONTENT_KINDS = %w[documents data].freeze
      MIN_JSON_VERSION = Gem::Version.new('2.8')

      class << self
        def to_h(book_set, content: 'documents')
          validate_book_set(book_set)
          validate_content_kind(content)

          {
            'rockbooks_format_version' => FORMAT_VERSION,
            'content'                  => content.dup,
            'chart_of_accounts'        => chart_of_accounts_to_h(
              book_set.chart_of_accounts, content: content
            ),
            'journals'                 => book_set.journals.map do |journal|
              journal_to_h(journal, content: content)
            end,
          }
        end

        def to_json(book_set, content: 'documents')
          check_json_version!
          "#{JSON.pretty_generate(to_h(book_set, content: content))}\n"
        end

        def to_yaml(book_set, content: 'documents')
          YAML.dump(to_h(book_set, content: content), line_width: -1)
        end

        def chart_of_accounts_to_h(chart, content: 'documents')
          unless chart.is_a?(ChartOfAccounts)
            raise Error, "Expected ChartOfAccounts, got #{chart.class}."
          end

          validate_content_kind(content)

          hash = { 'doc_type' => chart.doc_type.dup }
          hash['text_file_name'] = chart.text_file_name.dup if content == 'documents'
          hash['title'] = chart.title.dup
          hash['entity'] = chart.entity.dup
          hash['start_date'] = chart.start_date.iso8601
          hash['end_date'] = chart.end_date.iso8601
          if content == 'documents'
            hash['items'] = chart.items.map { |item| chart_item_to_h(item) }
          else
            hash['accounts'] = chart.accounts.map { |account| account_to_h(account) }
          end
          hash
        end

        def journal_to_h(journal, content: 'documents')
          unless journal.is_a?(Journal)
            raise Error, "Expected Journal, got #{journal.class}."
          end

          validate_content_kind(content)

          hash = { 'doc_type' => journal.doc_type.dup }
          hash['text_file_name'] = journal.text_file_name.dup if content == 'documents'
          hash['title'] = journal.title.dup
          hash['short_name'] = journal.short_name.dup
          unless journal.general_journal?
            hash['account_code'] = journal.account_code.dup
            hash['debit_or_credit'] = journal.debit_or_credit.to_s
          end
          if content == 'documents'
            hash['items'] = journal.items.map { |item| journal_item_to_h(item) }
          else
            hash['entries'] = journal.entries.map { |entry| entry_to_h(entry) }
          end
          hash
        end

        def check_json_version!
          return if Gem::Version.new(JSON::VERSION) >= MIN_JSON_VERSION

          raise Error, "Canonical JSON serialization requires json >= #{MIN_JSON_VERSION} " \
            "(loaded #{JSON::VERSION}); install a newer json gem."
        end

        private def validate_book_set(book_set)
          return if book_set.is_a?(BookSet)

          raise Error, "Expected BookSet, got #{book_set.class}."
        end

        private def validate_content_kind(content)
          return if content.is_a?(String) && CONTENT_KINDS.include?(content)

          raise Error, "Invalid content kind #{content.inspect}. Must be one of: #{CONTENT_KINDS.join(', ')}."
        end

        private def chart_item_to_h(item)
          case item
          when Account   then account_to_h(item)
          when TextBlock then text_block_to_h(item)
          else raise Error, "Unexpected chart item #{item.class}."
          end
        end

        private def journal_item_to_h(item)
          case item
          when JournalEntry then entry_to_h(item)
          when TextBlock    then text_block_to_h(item)
          else raise Error, "Unexpected journal item #{item.class}."
          end
        end

        private def account_to_h(account)
          {
            'code' => account.code.dup,
            'type' => account.type.to_s,
            'name' => account.name.dup,
          }
        end

        private def entry_to_h(entry)
          hash = { 'date' => entry.date.iso8601 }
          hash['total'] = RockBooks.format_amount(entry.total) unless entry.total.nil?
          hash['lines'] = entry.lines.map { |line| entry_line_to_h(line) }
          hash['description'] = entry.description.dup unless entry.description.empty?
          hash['receipts'] = entry.receipts.map(&:dup) unless entry.receipts.empty?
          hash
        end

        private def entry_line_to_h(line)
          {
            'account_code' => line.account_code.dup,
            'amount'       => RockBooks.format_amount(line.amount),
          }
        end

        private def text_block_to_h(block)
          { 'text' => block.text.dup }
        end
      end
    end
  end
end
