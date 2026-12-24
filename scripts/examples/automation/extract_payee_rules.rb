#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'optparse'
require_relative 'lib/csv_automation'

module RockBooks
  module Automation
    # Bootstraps a YAML payee-rules file from a prior year's CSV export and completed
    # RockBooks journal (.txt) by matching transactions on (date, amount).
    class PayeeRulesExtractor
      ENTRY_LINE_REGEX = /\A(\d[\d-]*)\s+(-?\d+(?:\.\d+)?)\s+(\S+)\s*\z/

      def initialize(csv_path:, journal_path:, chart_path: nil, debit_or_credit: 'debit')
        @csv_path = csv_path
        @journal_path = journal_path
        @chart_path = chart_path
        @debit_or_credit = debit_or_credit
      end

      def call
        csv_rows = Automation.parse_csv_rows(@csv_path, debit_or_credit: @debit_or_credit)
          .reject { |row| row['csv_type'] == 'Payment' }
        journal_entries = load_journal_entries
        matched, unmatched_csv, unmatched_journal = match_rows(csv_rows, journal_entries)
        rules_doc = build_rules_document(matched)

        {
          'rules'             => rules_doc,
          'matched_count'     => matched.size,
          'unmatched_csv'     => unmatched_csv,
          'unmatched_journal' => unmatched_journal,
        }
      end

      def to_yaml(rules_doc)
        header = <<~YAML
          # Payee-to-account categorization rules for RockBooks CSV automation.
          # Review `conflicts` below, pick one account code per vendor, and move each
          # resolved entry into `exact` or `patterns` (then delete `conflicts`).
          # Payees matching `always_review` are never auto-categorized.
        YAML
        "#{header}#{YAML.dump(rules_doc, line_width: -1)}"
      end

      private def load_journal_entries
        return parse_with_rockbooks if @chart_path

        parse_journal_lightweight
      end

      private def parse_with_rockbooks
        chart = Automation.load_chart_of_accounts(@chart_path)
        journal = RockBooks::Text::JournalParser.parse_file(chart, @journal_path)
        journal.entries.filter_map do |entry|
          next if entry.split?

          {
            'date'         => entry.date.iso8601,
            'amount'       => Automation.format_amount(entry.total),
            'account_code' => entry.lines.first.account_code,
            'description'  => entry.description,
            'receipts'     => entry.receipts,
          }
        end
      end

      private def parse_journal_lightweight
        entries = []
        current = nil
        date_prefix = ''

        File.readlines(@journal_path, chomp: true, encoding: 'bom|utf-8').each do |line|
          stripped = line.strip
          if stripped.start_with?('@date_prefix:')
            date_prefix = stripped.split('@date_prefix:', 2).last.strip
          elsif stripped.start_with?('@', '#') || stripped.empty?
            next
          elsif (match = ENTRY_LINE_REGEX.match(stripped))
            entries << finalize_lightweight_entry(current) if current
            raw_date, raw_amt, acct = match.captures
            full_date = Automation::ISO_DATE_REGEX.match?(raw_date) ? raw_date : "#{date_prefix}#{raw_date}"
            current = {
              'date'         => Date.iso8601(full_date).iso8601,
              'amount'       => Automation.format_amount(Automation.parse_decimal_cents(raw_amt)),
              'account_code' => acct,
              'desc_lines'   => [],
              'receipts'     => [],
            }
          elsif current
            if stripped.start_with?('Receipt:')
              receipt = stripped.split('Receipt:', 2).last.strip
              current['receipts'] << receipt unless receipt.empty?
            else
              current['desc_lines'] << line
            end
          end
        end

        entries << finalize_lightweight_entry(current) if current
        entries
      end

      private def finalize_lightweight_entry(entry)
        {
          'date'         => entry['date'],
          'amount'       => entry['amount'],
          'account_code' => entry['account_code'],
          'description'  => entry['desc_lines'].join("\n"),
          'receipts'     => entry['receipts'],
        }
      end

      private def match_rows(csv_rows, journal_entries)
        pool = Hash.new { |hash, key| hash[key] = [] }
        journal_entries.each { |entry| pool[[entry['date'], entry['amount']]] << entry }

        matched = []
        unmatched_csv = []
        csv_rows.each do |row|
          bucket = pool[[row['date'], row['amount']]]
          if bucket && !bucket.empty?
            matched << { 'csv' => row, 'journal' => bucket.shift }
          else
            unmatched_csv << row
          end
        end

        unmatched_journal = pool.values.flatten
        [matched, unmatched_csv, unmatched_journal]
      end

      private def build_rules_document(matched)
        always_review_regexes = DEFAULT_ALWAYS_REVIEW_PATTERNS.map do |pat|
          [pat, Regexp.new(pat, Regexp::IGNORECASE)]
        end

        exact_groups = Hash.new { |h, k| h[k] = [] }
        pattern_groups = Hash.new { |h, k| h[k] = [] }
        seen_always_review = []

        matched.each do |pair|
          clean = pair['csv']['clean_description']
          flagged = always_review_regexes.find { |_, rx| rx.match?(clean) }
          if flagged
            seen_always_review << flagged.first unless seen_always_review.include?(flagged.first)
            next
          end

          dyn_regex = Automation.detect_dynamic_pattern(clean)
          if dyn_regex
            pattern_groups[dyn_regex] << pair
          else
            exact_groups[clean] << pair
          end
        end

        exact = {}
        patterns = []
        conflicts = {}

        exact_groups.keys.sort.each do |payee|
          summarize_group(payee, exact_groups[payee], exact: exact, conflicts: conflicts)
        end

        pattern_groups.keys.sort.each do |regex_str|
          summarize_pattern_group(regex_str, pattern_groups[regex_str],
            patterns: patterns, conflicts: conflicts)
        end

        always_review = if seen_always_review.empty?
          DEFAULT_ALWAYS_REVIEW_PATTERNS.dup
        else
          seen_always_review
        end

        doc = {
          'exact'         => exact,
          'patterns'      => patterns,
          'always_review' => always_review,
        }
        doc['conflicts'] = conflicts unless conflicts.empty?
        doc
      end

      private def summarize_group(payee, pairs, exact:, conflicts:)
        acct_counts = pairs.map { |p| p['journal']['account_code'] }.tally
        if acct_counts.size == 1
          body = build_rule_body(pairs, acct_counts.keys.first)
          exact[payee] = body.keys == ['account_code'] ? body['account_code'] : body
        else
          conflicts[payee] = build_conflict_body(pairs, acct_counts)
        end
      end

      private def summarize_pattern_group(regex_str, pairs, patterns:, conflicts:)
        acct_counts = pairs.map { |p| p['journal']['account_code'] }.tally
        if acct_counts.size == 1
          patterns << { 'match' => regex_str }.merge(build_rule_body(pairs, acct_counts.keys.first))
        else
          conflicts[regex_str] = build_conflict_body(pairs, acct_counts)
        end
      end

      private def build_rule_body(pairs, account_code)
        rule = { 'account_code' => account_code }
        year = pairs.first['csv']['date'][0, 4]
        all_receipts = pairs.flat_map { |p| p['journal']['receipts'] }
        template = Automation.receipt_template_for(all_receipts, year)
        rule['receipt'] = template if template
        rule
      end

      private def build_conflict_body(pairs, acct_counts)
        body = {
          'account_codes' => acct_counts.sort_by { |_, count| -count }.to_h,
        }
        year = pairs.first['csv']['date'][0, 4]
        template = Automation.receipt_template_for(pairs.flat_map { |p| p['journal']['receipts'] }, year)
        body['receipt'] = template if template
        body
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = { debit_or_credit: 'debit' }
  parser = OptionParser.new do |opts|
    opts.banner = 'Usage: extract_payee_rules.rb --csv FILE --journal FILE --output FILE [options]'
    opts.on('--csv FILE', 'Prior-year bank/credit-card CSV file (required)') { |v| options[:csv] = v }
    opts.on('--journal FILE', 'Prior-year RockBooks journal .txt file (required)') do |v|
      options[:journal] = v
    end
    opts.on('--output FILE', 'Destination YAML payee rules file (required)') { |v| options[:output] = v }
    opts.on('--chart FILE', 'Optional chart of accounts (.txt/.json/.yaml) for strict journal parsing') do |v|
      options[:chart] = v
    end
    opts.on('--debit-or-credit SIDE', %w[debit credit], 'Journal side (default: debit)') do |v|
      options[:debit_or_credit] = v
    end
  end
  parser.parse!

  missing = %i[csv journal output].select { |key| options[key].nil? }
  unless missing.empty?
    warn "Missing required option(s): #{missing.map { |k| "--#{k}" }.join(', ')}"
    warn parser
    exit 1
  end

  extractor = RockBooks::Automation::PayeeRulesExtractor.new(
    csv_path:        options[:csv],
    journal_path:    options[:journal],
    chart_path:      options[:chart],
    debit_or_credit: options[:debit_or_credit]
  )
  result = extractor.call
  rules_doc = result['rules']

  FileUtils.mkdir_p(File.dirname(options[:output]))
  File.write(options[:output], extractor.to_yaml(rules_doc))

  puts "Wrote #{options[:output]}"
  puts "  Matched transactions: #{result['matched_count']}"
  puts "  Exact rules:          #{rules_doc['exact'].size}"
  puts "  Pattern rules:        #{rules_doc['patterns'].size}"
  puts "  Always-review rules:  #{rules_doc['always_review'].size}"
  puts "  Conflicts to resolve: #{(rules_doc['conflicts'] || {}).size}"
  unless result['unmatched_csv'].empty?
    puts "  Unmatched CSV rows (#{result['unmatched_csv'].size}):"
    result['unmatched_csv'].each do |row|
      puts "    row #{row['csv_row']}: #{row['date']} #{row['amount']} #{row['clean_description']}"
    end
  end
  unless result['unmatched_journal'].empty?
    puts "  Unmatched journal entries (#{result['unmatched_journal'].size}):"
    result['unmatched_journal'].each do |entry|
      puts "    #{entry['date']} #{entry['amount']} #{entry['account_code']}"
    end
  end
end
