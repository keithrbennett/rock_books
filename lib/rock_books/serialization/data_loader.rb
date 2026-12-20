# frozen_string_literal: true

require 'date'
require 'json'
require 'yaml'

require_relative '../constants'
require_relative '../documents/book_set'
require_relative '../documents/chart_of_accounts'
require_relative '../documents/journal'
require_relative '../documents/journal_entry'
require_relative '../errors/account_not_found_error'
require_relative '../errors/date_range_error'
require_relative '../errors/error'
require_relative '../errors/error_collector'
require_relative '../errors/transaction_not_balanced_error'
require_relative '../helpers/parse_helper'
require_relative '../text/chart_of_accounts_parser'
require_relative '../types/account'
require_relative '../types/account_type'
require_relative '../types/entry_line'
require_relative '../types/text_block'
require_relative '../validation/book_set_validator'
require_relative 'serializer'

module RockBooks
  module Serialization
    # Loads and validates a BookSet from canonical JSON or YAML input files
    # (`content: 'documents'` or `content: 'data'`). Collects all validation
    # errors with JSON-path locations via ErrorCollector, matching BookSetLoader's
    # multi-error reporting and cascading-error suppression.
    class DataLoader
      TOP_LEVEL_KEYS = %w[rockbooks_format_version content chart_of_accounts journals].freeze
      CHART_KEYS_DOCUMENTS = %w[doc_type text_file_name title entity start_date end_date items].freeze
      CHART_KEYS_DATA = %w[doc_type title entity start_date end_date accounts].freeze
      ACCOUNT_KEYS = %w[code type name].freeze
      ENTRY_LINE_KEYS = %w[account_code amount].freeze
      REGULAR_ENTRY_KEYS = %w[date total lines description receipts].freeze
      GENERAL_ENTRY_KEYS = %w[date lines description receipts].freeze

      ISO_DATE_REGEX = /\A\d{4}-\d{2}-\d{2}\z/
      CANONICAL_AMOUNT_REGEX = /\A-?(?:0|[1-9]\d*)\.\d{2}\z/
      DIRECTIVE_LINE_REGEX = /\A@[A-Za-z_][\w.-]*:/

      JournalMeta = Data.define(:short_name, :text_file_name, :filespec, :short_name_rejected) do
        def short_name_rejected? = short_name_rejected
      end

      class << self
        def from_file(path, stderr: $stderr)
          ext = File.extname(path).downcase
          unless %w[.json .yaml .yml].include?(ext)
            raise Error, "Unsupported input file extension '#{ext}' for '#{path}'. " \
              'Expected .json, .yaml, or .yml.'
          end

          raw = read_utf8_file(path)
          if ext == '.json'
            from_json(raw, source: path, stderr: stderr)
          else
            from_yaml(raw, source: path, stderr: stderr)
          end
        end

        def from_json(json_string, source: nil, stderr: $stderr)
          text = validate_utf8_string(json_string, label: 'JSON', source: source)
          data = begin
            JSON.parse(text)
          rescue JSON::ParserError => e
            raise Error, "Invalid JSON#{source_fragment(source)}: #{e.message}"
          end
          from_hash(data, source: source, stderr: stderr)
        end

        def from_yaml(yaml_string, source: nil, stderr: $stderr)
          text = validate_utf8_string(yaml_string, label: 'YAML', source: source)
          data = begin
            stream = Psych.parse_stream(text)
            if stream.children.size > 1
              raise Error, "Invalid YAML#{source_fragment(source)}: " \
                'multiple YAML documents are not supported.'
            end

            check_yaml_duplicate_keys(stream, source: source)
            YAML.safe_load(text)
          rescue Psych::DisallowedClass => e
            hint = if e.message.include?('Date') || e.message.include?('Time')
              ". Quote ISO dates as strings (for example, '2018-01-01')"
            else
              ''
            end
            raise Error, "Invalid YAML#{source_fragment(source)}: #{e.message}#{hint}."
          rescue Psych::Exception => e
            raise Error, "Invalid YAML#{source_fragment(source)}: #{e.message}"
          end
          from_hash(data, source: source, stderr: stderr)
        end

        def from_hash(data, source: nil, stderr: $stderr)
          new(data, source: source, stderr: stderr).load
        end

        private def read_utf8_file(path)
          content = File.binread(path).force_encoding(Encoding::UTF_8)
          unless content.valid_encoding? && !content.include?("\0")
            raise Error, "Input file '#{path}' is not valid UTF-8 text."
          end

          content.delete_prefix(ParseHelper::BYTE_ORDER_MARK)
        rescue SystemCallError => e
          raise Error, "Cannot read input file '#{path}': #{e.message}"
        end

        private def validate_utf8_string(raw, label:, source:)
          unless raw.is_a?(String)
            raise Error, "Expected #{label} String#{source_fragment(source)}, got #{raw.class}."
          end

          text = (raw.encoding == Encoding::UTF_8) ? raw : raw.dup.force_encoding(Encoding::UTF_8)
          unless text.valid_encoding? && !text.include?("\0")
            raise Error, "#{label} input#{source_fragment(source)} is not valid UTF-8 text."
          end

          text.delete_prefix(ParseHelper::BYTE_ORDER_MARK)
        end

        private def source_fragment(source)
          source ? " in '#{source}'" : ''
        end

        private def check_yaml_duplicate_keys(node, source:)
          return unless node

          case node
          when Psych::Nodes::Document, Psych::Nodes::Stream, Psych::Nodes::Sequence
            node.children&.each { |child| check_yaml_duplicate_keys(child, source: source) }
          when Psych::Nodes::Mapping
            seen = {}
            node.children.each_slice(2) do |key_node, val_node|
              if key_node.is_a?(Psych::Nodes::Scalar)
                if seen.key?(key_node.value)
                  raise Error, "Invalid YAML#{source_fragment(source)}: duplicate key " \
                    "#{key_node.value.inspect} (line #{key_node.start_line + 1})."
                end

                seen[key_node.value] = true
              end
              check_yaml_duplicate_keys(val_node, source: source)
            end
          end
        end
      end

      def initialize(data, source: nil, stderr: $stderr)
        @data = data
        @source = source
        @stderr = stderr
        @collector = ErrorCollector.new
        @warnings = []
      end

      def load
        validate_envelope
        @content = @data['content']

        check_allowed_keys(@data, TOP_LEVEL_KEYS, 'root')
        chart_data = @data['chart_of_accounts']
        journals_data = @data['journals']

        chart_valid_hash = check_top_level_containers(chart_data, journals_data)
        unless chart_valid_hash
          @collector.raise_if_any
        end

        chart, chart_lookup, chart_file_name = parse_chart_of_accounts(chart_data)
        journals = if journals_data.is_a?(Array) && !journals_data.empty?
          parse_journals(journals_data, chart_lookup, chart_file_name)
        else
          []
        end

        @collector.raise_if_any
        @warnings.each { |warning| @stderr.puts(warning) }
        BookSet.new(chart_of_accounts: chart, journals: journals)
      end

      private def documents_mode?
        @content == 'documents'
      end

      private def source_fragment
        @source ? " in '#{@source}'" : ''
      end

      private def format_location(path)
        @source ? "#{path} in '#{@source}'" : path
      end

      private def add_error(message)
        @collector.add(Error.new("#{message}#{source_fragment}."))
      end

      private def validate_envelope
        unless @data.is_a?(Hash)
          raise Error, "Expected top-level object#{source_fragment}, got #{@data.class}."
        end

        check_no_symbol_keys(@data, 'root')
        validate_format_version(@data)
        validate_content_field(@data)
      end

      private def check_no_symbol_keys(obj, path)
        case obj
        when Hash
          if obj.keys.any?(Symbol)
            raise Error, "Input hash keys must be Strings, not Symbols (at #{path})#{source_fragment}."
          end

          obj.each { |k, v| check_no_symbol_keys(v, "#{path}.#{k}") }
        when Array
          obj.each_with_index { |elem, idx| check_no_symbol_keys(elem, "#{path}[#{idx}]") }
        end
      end

      private def validate_format_version(hash)
        unless hash.key?('rockbooks_format_version')
          raise Error, "Missing required key 'rockbooks_format_version'#{source_fragment}."
        end

        version = hash['rockbooks_format_version']
        unless version.is_a?(Integer)
          raise Error, "Invalid rockbooks_format_version #{version.inspect}#{source_fragment}: " \
            "must be exact integer #{FORMAT_VERSION}."
        end

        if version > FORMAT_VERSION
          raise Error, "Unsupported rockbooks_format_version #{version}#{source_fragment}: " \
            "this version of RockBooks supports format version #{FORMAT_VERSION}. " \
            'A newer version of RockBooks is required.'
        end

        return if version >= 1

        raise Error, "Invalid rockbooks_format_version #{version}#{source_fragment}: " \
          "must be #{FORMAT_VERSION}."
      end

      private def validate_content_field(hash)
        unless hash.key?('content')
          raise Error, "Missing required key 'content'#{source_fragment}."
        end

        content = hash['content']
        if content == 'results'
          raise Error, "Unsupported content 'results'#{source_fragment}: " \
            "DataLoader only loads input files (#{Serializer::CONTENT_KINDS.join(', ')})."
        end

        return if content.is_a?(String) && Serializer::CONTENT_KINDS.include?(content)

        raise Error, "Invalid content #{content.inspect}#{source_fragment}: " \
          "must be one of #{Serializer::CONTENT_KINDS.join(', ')}."
      end

      private def check_top_level_containers(chart_data, journals_data)
        chart_ok = true
        if !@data.key?('chart_of_accounts')
          add_error("Missing required key 'chart_of_accounts'")
          chart_ok = false
        elsif !chart_data.nil? && !chart_data.is_a?(Hash)
          add_error("Expected 'chart_of_accounts' to be an object, got #{chart_data.class}")
          chart_ok = false
        elsif chart_data.nil?
          chart_ok = false
        end

        if !@data.key?('journals')
          add_error("Missing required key 'journals'")
        elsif !journals_data.nil? && (!journals_data.is_a?(Array) || journals_data.empty?)
          add_error("Expected 'journals' to be a non-empty array")
        end

        chart_ok
      end

      private def check_allowed_keys(hash, allowed_keys, path, forbidden: {})
        hash.each do |key, value|
          if !key.is_a?(String)
            add_error("Key #{key.inspect} at #{path} must be a String")
          elsif forbidden.key?(key)
            add_error(forbidden[key])
          elsif !allowed_keys.include?(key)
            add_error("Unknown key '#{key}' at #{path}")
          elsif value.nil?
            add_error("Explicit null value is not allowed at #{path}.#{key} " \
              '(omit optional keys when absent)')
          end
        end
      end

      private def parse_chart_of_accounts(hash)
        before_errors = @collector.errors.size
        path = 'chart_of_accounts'
        allowed = documents_mode? ? CHART_KEYS_DOCUMENTS : CHART_KEYS_DATA
        forbidden = chart_forbidden_keys(path)
        check_allowed_keys(hash, allowed, path, forbidden: forbidden)

        doc_type = parse_chart_doc_type(hash, path)
        text_file_name = parse_optional_text_file_name(
          hash, path, default: ChartOfAccounts::DEFAULT_TEXT_FILE_NAME
        )
        title = parse_required_string(hash, 'title', path)
        entity = parse_required_string(hash, 'entity', path)
        start_date = parse_required_date(hash, 'start_date', path)
        end_date = parse_required_date(hash, 'end_date', path)

        if start_date && end_date && start_date > end_date
          add_error("#{path} has a start_date (#{start_date}) later than its end_date (#{end_date})")
        end

        body_key = documents_mode? ? 'items' : 'accounts'
        items, accounts, rejected_codes = parse_chart_body(hash, body_key, path)

        has_errors = @collector.errors.size > before_errors
        chart = if has_errors
          nil
        else
          ChartOfAccounts.new(
            doc_type:       doc_type,
            text_file_name: text_file_name,
            title:          title,
            entity:         entity,
            start_date:     start_date,
            end_date:       end_date,
            items:          items
          )
        end

        lookup = Text::ChartOfAccountsParser::Lookup.new(
          accounts:         accounts,
          rejected_codes:   rejected_codes,
          start_date:       start_date,
          end_date:         end_date,
          chart_has_errors: has_errors
        )
        [chart, lookup, text_file_name]
      end

      private def chart_forbidden_keys(path)
        if documents_mode?
          {
            'accounts' => "Key 'accounts' is not allowed at #{path} when content is 'documents'; " \
              "use 'items'",
          }
        else
          {
            'text_file_name' => "Key 'text_file_name' is not allowed at #{path} when content is 'data'",
            'items'          => "Key 'items' is not allowed at #{path} when content is 'data'; " \
              "use 'accounts'",
          }
        end
      end

      private def parse_chart_doc_type(hash, path)
        return nil if hash.key?('doc_type') && hash['doc_type'].nil?

        unless hash.key?('doc_type')
          add_error("Missing required key 'doc_type' at #{path}")
          return nil
        end

        value = hash['doc_type']
        return value if value == ChartOfAccounts::DOC_TYPE

        add_error("Invalid doc_type #{value.inspect} at #{path}.doc_type: " \
          "must be '#{ChartOfAccounts::DOC_TYPE}'")
        nil
      end

      private def parse_chart_body(hash, body_key, path)
        return [[], [], []] if hash.key?(body_key) && hash[body_key].nil?

        unless hash.key?(body_key)
          add_error("Missing required key '#{body_key}' at #{path}")
          return [[], [], []]
        end

        raw_list = hash[body_key]
        unless raw_list.is_a?(Array)
          add_error("Expected '#{body_key}' at #{path}.#{body_key} to be an array, got #{raw_list.class}")
          return [[], [], []]
        end

        items = []
        accounts = []
        rejected_codes = []
        seen_codes = {}
        attempted_account = false

        raw_list.each_with_index do |raw_item, idx|
          item_path = "#{path}.#{body_key}[#{idx}]"
          unless raw_item.is_a?(Hash)
            attempted_account = true
            add_error("Expected object at #{item_path}, got #{raw_item.class}")
            next
          end

          if raw_item.key?('text')
            if documents_mode?
              block = parse_text_item(raw_item, item_path)
              append_text_block(items, block) if block
              if raw_item.keys.size > 1
                attempted_account = true
                record_rejected_code(raw_item['code'], rejected_codes)
              end
            else
              attempted_account = true
              record_rejected_code(raw_item['code'], rejected_codes)
              add_error("Text items are not allowed at #{item_path} when content is 'data'")
            end
            next
          end

          attempted_account = true
          account = parse_account_item(raw_item, item_path, seen_codes, rejected_codes)
          if account
            accounts << account
            items << account
          end
        end

        if accounts.empty? && !attempted_account
          add_error("Chart of accounts at #{path}.#{body_key} must contain at least one account")
        end

        [items, accounts, rejected_codes]
      end

      private def record_rejected_code(raw_code, rejected_codes)
        return unless raw_code.is_a?(String) && !raw_code.empty? && !rejected_codes.include?(raw_code)

        rejected_codes << raw_code
      end

      private def parse_account_item(hash, path, seen_codes, rejected_codes)
        check_allowed_keys(hash, ACCOUNT_KEYS, path)

        code = parse_account_code_field(hash, path, seen_codes)
        account_type = parse_account_type_field(hash, path)
        name = parse_required_string(hash, 'name', path)

        if code.nil? || account_type.nil? || name.nil?
          record_rejected_code(hash['code'], rejected_codes)
          return nil
        end

        seen_codes[code] = path
        Account.new(code: code, type: account_type.symbol, name: name)
      end

      private def parse_account_code_field(hash, path, seen_codes)
        return nil if hash.key?('code') && hash['code'].nil?

        unless hash.key?('code')
          add_error("Missing required key 'code' at #{path}")
          return nil
        end

        code = hash['code']
        unless code.is_a?(String) && Account::PERMITTED_CODE_CHAR_REGEX.match?(code)
          add_error("Invalid account code #{code.inspect} at #{path}.code: " \
            'may only contain letters, numbers, underscores, hyphens, and periods')
          return nil
        end

        if seen_codes.key?(code)
          add_error("Duplicate account code '#{code}' at #{path}.code (first defined at #{seen_codes[code]})")
          return nil
        end

        code
      end

      private def parse_account_type_field(hash, path)
        return nil if hash.key?('type') && hash['type'].nil?

        unless hash.key?('type')
          add_error("Missing required key 'type' at #{path}")
          return nil
        end

        AccountType.from_word(hash['type'])
      rescue Error => e
        add_error("#{e.message.delete_suffix('.')} at #{path}.type")
        nil
      end

      private def parse_journals(journals_data, chart_lookup, chart_file_name)
        journals = []
        journal_metas = []

        journals_data.each_with_index do |raw_journal, idx|
          path = "journals[#{idx}]"
          unless raw_journal.is_a?(Hash)
            add_error("Expected object at #{path}, got #{raw_journal.class}")
            next
          end

          journal, meta = parse_journal(raw_journal, path, chart_lookup)
          journals << journal if journal
          journal_metas << meta if meta
        end

        Validation::BookSetValidator.validate_book_set_names(
          journals:             journal_metas,
          chart_text_file_name: documents_mode? ? chart_file_name : nil,
          error_collector:      @collector
        )

        journals
      end

      private def parse_journal(hash, path, chart_lookup)
        before_errors = @collector.errors.size
        doc_type = parse_journal_doc_type(hash, path)
        general = (doc_type == 'general_journal')

        allowed, forbidden = journal_key_rules(path, general: general)
        check_allowed_keys(hash, allowed, path, forbidden: forbidden)

        title = parse_required_string(hash, 'title', path)
        short_name, short_name_rejected = parse_journal_short_name(hash, path)
        default_file = short_name ? "#{short_name}.txt" : nil
        text_file_name = parse_optional_text_file_name(hash, path, default: default_file)

        account_code, debit_or_credit = if doc_type == 'journal'
          parse_regular_journal_account(hash, path, chart_lookup)
        else
          [nil, nil]
        end

        body_key = documents_mode? ? 'items' : 'entries'
        items = if doc_type
          parse_journal_body(
            hash, body_key, path,
            general: general, account_code: account_code,
            debit_or_credit: debit_or_credit, short_name: short_name,
            chart_lookup: chart_lookup
          )
        else
          []
        end

        has_errors = @collector.errors.size > before_errors
        can_build = !has_errors && doc_type && (general || !debit_or_credit.nil?)
        journal = if can_build
          Journal.new(
            doc_type:        doc_type,
            text_file_name:  text_file_name,
            title:           title,
            short_name:      short_name,
            account_code:    account_code,
            debit_or_credit: debit_or_credit,
            items:           items
          )
        end

        meta = JournalMeta.new(
          short_name:          short_name,
          text_file_name:      documents_mode? ? (journal&.text_file_name || text_file_name) : nil,
          filespec:            format_location(path),
          short_name_rejected: short_name_rejected
        )
        [journal, meta]
      end

      private def journal_key_rules(path, general:)
        allowed = %w[doc_type title short_name]
        allowed << 'text_file_name' if documents_mode?
        allowed.push('account_code', 'debit_or_credit') unless general
        allowed << (documents_mode? ? 'items' : 'entries')

        forbidden = {
          'date_prefix' => "Key 'date_prefix' is not allowed at #{path} (dates must be full YYYY-MM-DD)",
        }
        if documents_mode?
          forbidden['entries'] = "Key 'entries' is not allowed at #{path} when content is 'documents'; " \
            "use 'items'"
        else
          forbidden['text_file_name'] = "Key 'text_file_name' is not allowed at #{path} " \
            "when content is 'data'"
          forbidden['items'] = "Key 'items' is not allowed at #{path} when content is 'data'; use 'entries'"
        end
        if general
          forbidden['account_code'] = "Key 'account_code' is not allowed on a general_journal at #{path}"
          forbidden['debit_or_credit'] = "Key 'debit_or_credit' is not allowed on a general_journal " \
            "at #{path}"
        end

        [allowed, forbidden]
      end

      private def parse_journal_doc_type(hash, path)
        return nil if hash.key?('doc_type') && hash['doc_type'].nil?

        unless hash.key?('doc_type')
          add_error("Missing required key 'doc_type' at #{path}")
          return nil
        end

        value = hash['doc_type']
        return value if Journal::DOC_TYPES.include?(value)

        add_error("Invalid doc_type #{value.inspect} at #{path}.doc_type: " \
          "must be one of #{Journal::DOC_TYPES.join(', ')}")
        nil
      end

      private def parse_journal_short_name(hash, path)
        return [nil, true] if hash.key?('short_name') && hash['short_name'].nil?

        unless hash.key?('short_name')
          add_error("Missing required key 'short_name' at #{path}")
          return [nil, true]
        end

        value = hash['short_name']
        if value.is_a?(String) && Journal::PERMITTED_SHORT_NAME_REGEX.match?(value)
          [value, false]
        else
          add_error("Invalid short_name #{value.inspect} at #{path}.short_name: " \
            'must start with a word character and contain only letters, digits, underscores, ' \
            'hyphens, and periods')
          [nil, true]
        end
      end

      private def parse_regular_journal_account(hash, path, chart_lookup)
        account_code = parse_regular_account_code(hash, path, chart_lookup)
        debit_or_credit = parse_regular_debit_or_credit(hash, path, account_code, chart_lookup)
        [account_code, debit_or_credit]
      end

      private def parse_regular_account_code(hash, path, chart_lookup)
        return nil if hash.key?('account_code') && hash['account_code'].nil?

        unless hash.key?('account_code')
          add_error("Missing required key 'account_code' at #{path}")
          return nil
        end

        code = hash['account_code']
        unless code.is_a?(String) && !code.empty? && /\A\S+\z/.match?(code) && !/[[:cntrl:]]/.match?(code)
          add_error("Invalid account_code #{code.inspect} at #{path}.account_code: " \
            'must be a non-empty string without whitespace')
          return nil
        end

        unless chart_lookup.declared?(code)
          @collector.add(AccountNotFoundError.new(
            code,
            location:          format_location("#{path}.account_code"),
            chart_of_accounts: chart_lookup
          ))
          return nil
        end

        code
      end

      private def parse_regular_debit_or_credit(hash, path, account_code, chart_lookup)
        if hash.key?('debit_or_credit')
          return nil if hash['debit_or_credit'].nil?

          side = hash['debit_or_credit']
          unless %w[debit credit].include?(side)
            add_error("Invalid debit_or_credit #{side.inspect} at #{path}.debit_or_credit: " \
              "must be 'debit' or 'credit'")
            return nil
          end
          return side.to_sym
        end

        return nil unless account_code
        return chart_lookup.debit_or_credit_for_code(account_code) if chart_lookup.include?(account_code)

        unless chart_lookup.chart_has_errors?
          add_error("Cannot determine debit_or_credit for account '#{account_code}' at #{path}")
        end
        nil
      end

      private def parse_journal_body(hash, body_key, path, general:, account_code:, debit_or_credit:,
        short_name:, chart_lookup:)
        return [] if hash.key?(body_key) && hash[body_key].nil?

        unless hash.key?(body_key)
          add_error("Missing required key '#{body_key}' at #{path}")
          return []
        end

        raw_list = hash[body_key]
        unless raw_list.is_a?(Array)
          add_error("Expected '#{body_key}' at #{path}.#{body_key} to be an array, got #{raw_list.class}")
          return []
        end

        items = []
        raw_list.each_with_index do |raw_item, idx|
          item_path = "#{path}.#{body_key}[#{idx}]"
          unless raw_item.is_a?(Hash)
            add_error("Expected object at #{item_path}, got #{raw_item.class}")
            next
          end

          if raw_item.key?('text')
            if documents_mode?
              block = parse_text_item(raw_item, item_path)
              append_text_block(items, block) if block
            else
              add_error("Text items are not allowed at #{item_path} when content is 'data'")
            end
            next
          end

          entry = parse_entry_item(
            raw_item, item_path,
            general: general, account_code: account_code,
            debit_or_credit: debit_or_credit, short_name: short_name,
            chart_lookup: chart_lookup
          )
          items << entry if entry
        end

        items
      end

      private def parse_entry_item(hash, path, general:, account_code:, debit_or_credit:,
        short_name:, chart_lookup:)
        before_errors = @collector.errors.size
        allowed = general ? GENERAL_ENTRY_KEYS : REGULAR_ENTRY_KEYS
        forbidden = {}
        forbidden['total'] = "Key 'total' is not allowed on a general_journal entry at #{path}" if general
        check_allowed_keys(hash, allowed, path, forbidden: forbidden)

        date = parse_entry_date(hash, path, chart_lookup)
        total = general ? nil : parse_required_amount(hash, 'total', path)
        lines = parse_entry_lines(hash, path, chart_lookup)
        description = parse_optional_description(hash, path)
        receipts = parse_optional_receipts(hash, path)

        balanced = entry_balanced?(
          total: total, lines: lines, general: general,
          debit_or_credit: debit_or_credit, path: path
        )

        if !general && account_code && date && lines&.any? { |l| l.account_code == account_code }
          label = short_name || '(untitled)'
          @warnings << "Warning: Journal '#{label}' entry on #{date} " \
            "references the journal's own account '#{account_code}'; the amounts will net out."
        end

        return nil if @collector.errors.size > before_errors || !balanced || date.nil? || lines.nil?
        return nil if !general && (total.nil? || debit_or_credit.nil?)

        JournalEntry.new(
          date:        date,
          total:       total,
          lines:       lines,
          description: description,
          receipts:    receipts
        )
      end

      private def parse_entry_date(hash, path, chart_lookup)
        date = parse_required_date(hash, 'date', path)
        return nil unless date

        unless chart_lookup.included_in_period?(date)
          @collector.add(DateRangeError.new(
            date:         date,
            start_date:   chart_lookup.start_date,
            end_date:     chart_lookup.end_date,
            extra_string: format_location("#{path}.date")
          ))
        end

        date
      end

      private def parse_entry_lines(hash, path, chart_lookup)
        return nil if hash.key?('lines') && hash['lines'].nil?

        unless hash.key?('lines')
          add_error("Missing required key 'lines' at #{path}")
          return nil
        end

        raw_lines = hash['lines']
        unless raw_lines.is_a?(Array) && !raw_lines.empty?
          add_error("Expected 'lines' at #{path}.lines to be a non-empty array")
          return nil
        end

        all_valid = true
        lines = []
        raw_lines.each_with_index do |raw_line, idx|
          line_path = "#{path}.lines[#{idx}]"
          unless raw_line.is_a?(Hash)
            add_error("Expected object at #{line_path}, got #{raw_line.class}")
            all_valid = false
            next
          end

          check_allowed_keys(raw_line, ENTRY_LINE_KEYS, line_path)
          code = parse_line_account_code(raw_line, line_path, chart_lookup)
          amount = parse_required_amount(raw_line, 'amount', line_path)
          if code && amount
            lines << EntryLine.new(account_code: code, amount: amount)
          else
            all_valid = false
          end
        end

        all_valid ? lines : nil
      end

      private def parse_line_account_code(hash, path, chart_lookup)
        return nil if hash.key?('account_code') && hash['account_code'].nil?

        unless hash.key?('account_code')
          add_error("Missing required key 'account_code' at #{path}")
          return nil
        end

        code = hash['account_code']
        unless code.is_a?(String) && !code.empty? && /\A\S+\z/.match?(code) && !/[[:cntrl:]]/.match?(code)
          add_error("Invalid account_code #{code.inspect} at #{path}.account_code: " \
            'must be a non-empty string without whitespace')
          return nil
        end

        unless chart_lookup.declared?(code)
          @collector.add(AccountNotFoundError.new(
            code,
            location:          format_location("#{path}.account_code"),
            chart_of_accounts: chart_lookup
          ))
          return nil
        end

        code
      end

      private def entry_balanced?(total:, lines:, general:, debit_or_credit:, path:)
        return true if lines.nil?

        line_sum = lines.sum(ZERO, &:amount)
        if general
          return true if line_sum.zero?

          @collector.add(TransactionNotBalancedError.new(line_sum, format_location(path)))
        else
          return true if total.nil? || debit_or_credit.nil? || line_sum == total

          discrepancy = (debit_or_credit == :credit) ? (total - line_sum) : (line_sum - total)
          @collector.add(TransactionNotBalancedError.new(discrepancy, format_location(path)))
        end
        false
      end

      private def parse_optional_description(hash, path)
        return '' unless hash.key?('description')
        return '' if hash['description'].nil?

        value = hash['description']
        unless value.is_a?(String) && !value.empty?
          add_error("Expected 'description' at #{path}.description to be a non-empty String " \
            '(omit key when absent)')
          return ''
        end

        if value.include?("\r")
          add_error("Description at #{path}.description cannot contain carriage returns")
          return ''
        end

        if value.end_with?("\n")
          add_error("Description at #{path}.description cannot end with a trailing newline")
          return ''
        end

        value.split("\n", -1).each_with_index do |line, line_idx|
          validate_description_line(line, "#{path}.description (line #{line_idx + 1})")
        end

        value
      end

      private def validate_description_line(line, location)
        stripped = line.strip
        reason = if stripped.empty?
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

        add_error("Invalid description line at #{location}: #{reason} (#{line.inspect})") if reason
      end

      private def parse_optional_receipts(hash, path)
        return [] unless hash.key?('receipts')
        return [] if hash['receipts'].nil?

        raw = hash['receipts']
        unless raw.is_a?(Array) && !raw.empty?
          add_error("Expected 'receipts' at #{path}.receipts to be a non-empty array " \
            '(omit key when absent)')
          return []
        end

        receipts = []
        raw.each_with_index do |item, idx|
          item_path = "#{path}.receipts[#{idx}]"
          if valid_single_line_string?(item)
            receipts << item
          else
            add_error("Invalid receipt #{item.inspect} at #{item_path}: " \
              'must be a non-empty single-line trimmed String')
          end
        end
        receipts
      end

      private def parse_text_item(hash, path)
        extra_keys = hash.keys - ['text']
        extra_keys.each do |key|
          add_error("Text item at #{path} cannot include additional key #{key.inspect}")
        end

        raw_text = hash['text']
        if raw_text.nil?
          add_error("Explicit null value is not allowed at #{path}.text")
          return nil
        end

        TextBlock.new(text: raw_text)
      rescue Error => e
        add_error("#{e.message.delete_suffix('.')} at #{path}.text")
        nil
      end

      private def append_text_block(items, block)
        if items.last.is_a?(TextBlock)
          items[-1] = TextBlock.new(text: "#{items.last.text}#{block.text}")
        else
          items << block
        end
      end

      private def parse_optional_text_file_name(hash, path, default:)
        return default unless documents_mode? && hash.key?('text_file_name')
        return default if hash['text_file_name'].nil?

        RockBooks.validate_text_file_name(hash['text_file_name'])
      rescue Error => e
        add_error("#{e.message.delete_suffix('.')} at #{path}.text_file_name")
        nil
      end

      private def parse_required_string(hash, key, path)
        return nil if hash.key?(key) && hash[key].nil?

        unless hash.key?(key)
          add_error("Missing required key '#{key}' at #{path}")
          return nil
        end

        value = hash[key]
        return value if valid_single_line_string?(value)

        add_error("Invalid #{key} #{value.inspect} at #{path}.#{key}: " \
          'must be a non-empty single-line trimmed String')
        nil
      end

      private def valid_single_line_string?(value)
        value.is_a?(String) && value.valid_encoding? && !value.empty? &&
          value == value.strip && !/[\r\n]/.match?(value)
      end

      private def parse_required_date(hash, key, path)
        return nil if hash.key?(key) && hash[key].nil?

        unless hash.key?(key)
          add_error("Missing required key '#{key}' at #{path}")
          return nil
        end

        value = hash[key]
        unless value.is_a?(String) && ISO_DATE_REGEX.match?(value)
          add_error("Invalid date #{value.inspect} at #{path}.#{key}: " \
            "must be an ISO 8601 'YYYY-MM-DD' string")
          return nil
        end

        Date.iso8601(value)
      rescue Date::Error
        add_error("Invalid calendar date '#{value}' at #{path}.#{key}")
        nil
      end

      private def parse_required_amount(hash, key, path)
        return nil if hash.key?(key) && hash[key].nil?

        unless hash.key?(key)
          add_error("Missing required key '#{key}' at #{path}")
          return nil
        end

        value = hash[key]
        if value.is_a?(Integer) || value.is_a?(Float)
          add_error("Amount at #{path}.#{key} must be a two-decimal string, not #{value.class} " \
            "(#{value.inspect}); quote amounts as strings (for example, \"750.00\")")
          return nil
        end

        unless value.is_a?(String)
          add_error("Amount at #{path}.#{key} must be a two-decimal string, got #{value.class}")
          return nil
        end

        if value == '-0.00' || !CANONICAL_AMOUNT_REGEX.match?(value)
          add_error("Invalid canonical amount #{value.inspect} at #{path}.#{key}: " \
            'must be an exact two-decimal string (for example, "750.00", never "-0.00")')
          return nil
        end

        decimal = BigDecimal(value)
        decimal.zero? ? ZERO : decimal
      end
    end
  end
end
