# frozen_string_literal: true

require 'bigdecimal'
require 'cgi/escape'
require 'date'
require 'json'
require 'yaml'

repo_lib = File.expand_path('../../../../lib', __dir__)
$LOAD_PATH.unshift(repo_lib) if File.directory?(repo_lib) && !$LOAD_PATH.include?(repo_lib)

require 'rock_books/constants'
require 'rock_books/documents/chart_of_accounts'
require 'rock_books/documents/journal'
require 'rock_books/documents/journal_entry'
require 'rock_books/serialization/data_loader'
require 'rock_books/text/chart_of_accounts_parser'
require 'rock_books/text/journal_parser'
require 'rock_books/text/writer'
require 'rock_books/types/entry_line'
require 'rock_books/types/text_block'

module RockBooks
  module Automation
    ISO_DATE_REGEX = /\A\d{4}-\d{2}-\d{2}\z/
    CANONICAL_AMOUNT_REGEX = /\A-?(?:0|[1-9]\d*)\.\d{2}\z/
    KNOWN_CSV_TYPES = %w[Sale Return Reversal Fee Adjustment].freeze
    MONTH_ABBRS = %w[Jan. Feb. Mar. Apr. May June July Aug. Sept. Oct. Nov. Dec.].freeze
    DIVIDER_WIDTH = 98

    DEFAULT_DYNAMIC_PATTERNS = [
      { match: /\AHEROKU\*\s+.*/i, regex: '\AHEROKU\*\s+' },
      { match: /\ACanva\*\s+.*/i, regex: '\ACanva\*\s+' },
      { match: /\AAMAZON MKTPL\*\S+/i, regex: '\AAMAZON MKTPL\*' },
      { match: /\ATORGUARD\s+\d+/i, regex: '\ATORGUARD\s+\d+' },
      { match: /\AAWARDWALLE\*\s+ORDER\s+\d+/i, regex: '\AAWARDWALLE\*\s+ORDER\s+\d+' },
      { match: /\AAIRASIA_FD\s+\S+/i, regex: '\AAIRASIA_FD\s+' },
      { match: /\ACURSOR USAGE\s+\S+/i, regex: '\ACURSOR USAGE\s+' },
    ].freeze

    DEFAULT_ALWAYS_REVIEW_PATTERNS = [
      '\AAMAZON MKTPL',
      '\AAMAZON MKTPLACE PMTS\z',
      '\AWWW COSTCO COM\z',
      '\AAPPLE\.COM/BILL\z',
      '\AOMISE\*',
      '\AWWW\.GBPRIMEP\*',
    ].freeze

    module_function def parse_decimal_cents(raw_amount, context: 'amount')
      text = raw_amount.to_s.strip
      unless /\A[+-]?(?:\d+(?:\.\d+)?|\.\d+)\z/.match?(text)
        raise ArgumentError, "Invalid #{context} #{raw_amount.inspect}"
      end

      decimal = BigDecimal(text)
      cents = decimal * 100
      unless cents == cents.fix
        raise ArgumentError, "Fractional cents in #{context} #{raw_amount.inspect}"
      end

      decimal
    end

    module_function def format_amount(amount)
      RockBooks.format_amount(amount)
    end

    module_function def parse_csv_date(raw_date, context: 'date')
      text = raw_date.to_s.strip
      if ISO_DATE_REGEX.match?(text)
        Date.iso8601(text)
      elsif %r{\A(\d{1,2})/(\d{1,2})/(\d{4})\z}.match?(text)
        month, day, year = text.split('/').map(&:to_i)
        Date.new(year, month, day)
      else
        raise ArgumentError, "Unsupported #{context} format #{raw_date.inspect}"
      end
    end

    module_function def clean_description(raw)
      CGI.unescapeHTML(raw.to_s).gsub(/\s+/, ' ').strip
    end

    # Minimal RFC 4180 CSV parser (handles quoted fields, escaped quotes `""`,
    # embedded commas/newlines, CRLF/LF, and UTF-8 BOM) so scripts run on Ruby
    # 3.4+/4.0+ without requiring the external `csv` gem.
    module_function def parse_rfc4180(text)
      content = text.delete_prefix("\uFEFF")
      rows = []
      row = []
      field = +''
      in_quotes = false
      idx = 0
      len = content.length

      while idx < len
        char = content[idx]
        if in_quotes
          if char == '"'
            if content[idx + 1] == '"'
              field << '"'
              idx += 1
            else
              in_quotes = false
            end
          else
            field << char
          end
        elsif char == '"' && field.empty?
          in_quotes = true
        elsif char == ','
          row << field
          field = +''
        elsif ["\r", "\n"].include?(char)
          idx += 1 if char == "\r" && content[idx + 1] == "\n"
          row << field
          rows << row unless row.size == 1 && row.first.empty?
          row = []
          field = +''
        else
          field << char
        end
        idx += 1
      end

      raise ArgumentError, 'Unclosed quoted field in CSV' if in_quotes

      if !field.empty? || !row.empty?
        row << field
        rows << row unless row.size == 1 && row.first.empty?
      end
      rows
    end

    module_function def parse_csv_rows(csv_path, debit_or_credit: 'debit')
      invert = (debit_or_credit.to_s == 'debit')
      raw_rows = parse_rfc4180(File.read(csv_path, encoding: 'UTF-8'))
      return [] if raw_rows.empty?

      headers = raw_rows.first.map { |h| h.to_s.strip }
      rows = []
      raw_rows.drop(1).each.with_index(2) do |values, line_num|
        row = headers.each_with_index.to_h { |h, idx| [h, values[idx]] }
        tx_date = parse_csv_date(row['Transaction Date'], context: "Transaction Date (row #{line_num})")
        post_date_raw = row['Post Date']
        post_date = if post_date_raw.nil? || post_date_raw.strip.empty?
          tx_date
        else
          parse_csv_date(post_date_raw, context: "Post Date (row #{line_num})")
        end

        raw_amount = parse_decimal_cents(row['Amount'], context: "Amount (row #{line_num})")
        signed_amount = invert ? -raw_amount : raw_amount
        raw_desc = row['Description'].to_s
        rows << {
          'csv_row'           => line_num,
          'date'              => tx_date.iso8601,
          'post_date'         => post_date.iso8601,
          'amount'            => format_amount(signed_amount),
          'raw_amount'        => format_amount(raw_amount),
          'csv_type'          => row['Type'].to_s.strip,
          'csv_category'      => row['Category'].to_s.strip,
          'raw_description'   => raw_desc,
          'clean_description' => clean_description(raw_desc),
          'memo'              => row['Memo'].to_s.strip,
        }
      end
      rows
    end

    module_function def statement_cycle(post_date, closing_day:, period_year: nil)
      date = post_date.is_a?(Date) ? post_date : Date.iso8601(post_date)
      if closing_day
        year = date.year
        month = date.month
        if date.day > closing_day
          month += 1
          if month > 12
            month = 1
            year += 1
          end
        end
        month_name = MONTH_ABBRS[month - 1]
        prefix = period_year && year != period_year ? "(#{year}) " : ''
        label = "#{prefix}#{month_name} #{closing_day} statement"
        [[year, month, closing_day], label]
      else
        month_name = MONTH_ABBRS[date.month - 1]
        label = "#{date.year} #{month_name}"
        [[date.year, date.month, 0], label]
      end
    end

    module_function def divider_line(label)
      prefix = "# ---- #{label}: "
      dashes = [DIVIDER_WIDTH - prefix.length, 4].max
      "#{prefix}#{'-' * dashes}"
    end

    module_function def load_chart_of_accounts(path)
      ext = File.extname(path).downcase
      if %w[.json .yaml .yml].include?(ext)
        RockBooks::Serialization::DataLoader.from_file(path).chart_of_accounts
      else
        RockBooks::Text::ChartOfAccountsParser.parse_file(path)
      end
    end

    module_function def detect_dynamic_pattern(clean_desc)
      rule = DEFAULT_DYNAMIC_PATTERNS.find { |item| item[:match].match?(clean_desc) }
      rule ? rule[:regex] : nil
    end

    module_function def receipt_template_for(receipts, year)
      multi = receipts.select { |r| r.start_with?('multi/') }.uniq
      return nil unless multi.size == 1

      multi.first.sub(/\b#{Regexp.escape(year.to_s)}\b/, '%{year}')
    end

    # Loads and matches YAML payee rules (`exact`, `patterns`, `always_review`).
    # Multiple files can be layered via `load_files`; later files override earlier ones.
    class PayeeRules
      ALWAYS_REVIEW_SENTINEL = 'always_review'

      attr_reader :exact, :patterns, :always_review

      def self.load_file(path)
        load_files([path])
      end

      def self.load_files(paths)
        exact = {}
        patterns = []
        always_review = []

        Array(paths).each do |path|
          data = YAML.safe_load_file(path) || {}
          unless data.is_a?(Hash)
            raise ArgumentError, "Expected YAML mapping in #{path}, got #{data.class}"
          end

          merge_exact!(exact, data['exact'] || {})
          patterns = merge_patterns(patterns, data['patterns'] || [])
          (data['always_review'] || []).each do |pat|
            pat_str = pat.to_s
            always_review << pat_str unless always_review.include?(pat_str)
          end
        end

        new(exact: exact, patterns: patterns, always_review: always_review)
      end

      def self.merge_exact!(target, incoming)
        incoming.each do |raw_payee, raw_rule|
          payee = raw_payee.to_s
          normalized = normalize_exact_rule(raw_rule)
          target[payee] = if !normalized['always_review'] && !normalized.key?('account_code') &&
              target[payee].is_a?(Hash) && !target[payee]['always_review']
            target[payee].merge(normalized)
          else
            normalized
          end
        end
      end

      def self.merge_patterns(existing, incoming)
        return existing if incoming.empty?

        incoming_matches = incoming.map { |rule| rule.fetch('match').to_s }
        kept = existing.reject { |rule| incoming_matches.include?(rule.fetch('match').to_s) }
        # Later files take precedence over earlier files.
        incoming + kept
      end

      def self.normalize_exact_rule(rule)
        case rule
        when ALWAYS_REVIEW_SENTINEL
          { 'always_review' => true }
        when String
          { 'account_code' => rule }
        when Hash
          rule.transform_keys(&:to_s)
        else
          raise ArgumentError, "Expected String or Hash for exact payee rule, got #{rule.class}"
        end
      end

      def initialize(exact: {}, patterns: [], always_review: [])
        @exact = exact.each_with_object({}) do |(payee, rule), acc|
          acc[payee.to_s] = self.class.normalize_exact_rule(rule)
        end
        @patterns = patterns.map do |rule|
          {
            'match'              => rule.fetch('match').to_s,
            'regex'              => Regexp.new(rule.fetch('match').to_s, Regexp::IGNORECASE),
            'account_code'       => rule['account_code'],
            'description'        => rule['description'],
            'receipt'            => rule['receipt'],
            'always_review'      => rule['always_review'] == true,
            'review_description' => rule['review_description'] == true,
            'review_note'        => rule['review_note'],
          }
        end
        @always_review = always_review.map do |pattern|
          [pattern.to_s, Regexp.new(pattern.to_s, Regexp::IGNORECASE)]
        end
      end

      def match(clean_desc)
        flagged = @always_review.find { |_, rx| rx.match?(clean_desc) }
        if flagged
          return {
            'matched'       => false,
            'always_review' => true,
            'rule_source'   => "always_review:#{flagged.first}",
          }
        end

        if @exact.key?(clean_desc)
          rule = @exact[clean_desc]
          if rule['always_review']
            return {
              'matched'       => false,
              'always_review' => true,
              'review_note'   => rule['review_note'],
              'rule_source'   => "exact:#{clean_desc}",
            }
          end
          return {
            'matched'            => true,
            'always_review'      => false,
            'account_code'       => rule['account_code'],
            'description'        => rule['description'],
            'receipt'            => rule['receipt'],
            'review_description' => rule['review_description'] == true,
            'review_note'        => rule['review_note'],
            'rule_source'        => "exact:#{clean_desc}",
          }
        end

        pat = @patterns.find { |rule| rule['regex'].match?(clean_desc) }
        if pat
          if pat['always_review']
            return {
              'matched'       => false,
              'always_review' => true,
              'review_note'   => pat['review_note'],
              'rule_source'   => "pattern:#{pat['match']}",
            }
          end
          return {
            'matched'            => true,
            'always_review'      => false,
            'account_code'       => pat['account_code'],
            'description'        => pat['description'],
            'receipt'            => pat['receipt'],
            'review_description' => pat['review_description'] == true,
            'review_note'        => pat['review_note'],
            'rule_source'        => "pattern:#{pat['match']}",
          }
        end

        { 'matched' => false, 'always_review' => false, 'rule_source' => nil }
      end
    end
  end
end
