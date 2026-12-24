#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'optparse'
require_relative 'lib/csv_automation'

module RockBooks
  module Automation
    # Converts a credit-card CSV export into a staging JSON file ready for
    # targeted agent or human review, applying YAML payee rules and optional
    # receipt filename matching.
    class CsvToStagingJson
      RECEIPT_STOPWORDS = %w[
        and annual bill card charge com corp fee fees for from inc monthly
        net order org pay payment payments pdf png jpg jpeg sub subscription
        the usa www
      ].freeze
      RECEIPT_DATE_WINDOW_DAYS = 3

      def initialize(
        csv_path:,
        account_code:,
        short_name:,
        title:,
        debit_or_credit: 'debit',
        chart_path: nil,
        start_date: nil,
        end_date: nil,
        rules_path: nil,
        rules_paths: nil,
        receipts_dir: nil,
        closing_day: nil
      )
        @csv_path = csv_path
        @account_code = account_code
        @short_name = short_name
        @title = title
        @debit_or_credit = debit_or_credit
        @chart_path = chart_path
        @start_date = parse_optional_date(start_date)
        @end_date = parse_optional_date(end_date)
        @rules_paths = Array(rules_paths) + Array(rules_path)
        @receipts_dir = receipts_dir
        @closing_day = closing_day
      end

      def call
        load_period_from_chart if @chart_path && (@start_date.nil? || @end_date.nil?)
        rules = @rules_paths.empty? ? PayeeRules.new : PayeeRules.load_files(@rules_paths)
        receipt_index = @receipts_dir ? index_receipts(@receipts_dir) : []

        all_rows = Automation.parse_csv_rows(@csv_path, debit_or_credit: @debit_or_credit)
        payments, non_payments = all_rows.partition { |row| row['csv_type'] == 'Payment' }
        in_period, out_of_period = partition_by_period(non_payments)

        period_year = infer_period_year(in_period)
        sorted = sort_rows(in_period, period_year: period_year)
        entries = sorted.map do |row, label|
          build_entry(row, statement_label: label, rules: rules, receipt_index: receipt_index)
        end

        build_payload(
          all_rows:      all_rows,
          payments:      payments,
          out_of_period: out_of_period,
          entries:       entries
        )
      end

      private def parse_optional_date(value)
        return nil if value.nil? || value.to_s.strip.empty?

        value.is_a?(Date) ? value : Date.iso8601(value.to_s.strip)
      end

      private def load_period_from_chart
        chart = Automation.load_chart_of_accounts(@chart_path)
        @start_date = chart.start_date if @start_date.nil?
        @end_date = chart.end_date if @end_date.nil?
      end

      private def partition_by_period(rows)
        return [rows, []] unless @start_date && @end_date

        rows.partition do |row|
          Date.iso8601(row['date']).between?(@start_date, @end_date)
        end
      end

      private def infer_period_year(rows)
        return @start_date.year if @start_date
        return Date.iso8601(rows.first['date']).year unless rows.empty?

        nil
      end

      private def sort_rows(rows, period_year:)
        annotated = rows.map do |row|
          cycle_key, label = Automation.statement_cycle(
            row['post_date'], closing_day: @closing_day, period_year: period_year
          )
          sort_key = if @closing_day
            [cycle_key, row['post_date'], row['date'], row['csv_row']]
          else
            [row['date'], row['post_date'], row['csv_row']]
          end
          [sort_key, row, label]
        end

        annotated.sort_by(&:first).map { |_, row, label| [row, label] }
      end

      private def build_entry(row, statement_label:, rules:, receipt_index:)
        match = rules.match(row['clean_description'])
        notes = []
        needs_review = false

        unless Automation::KNOWN_CSV_TYPES.include?(row['csv_type'])
          needs_review = true
          notes << "Unrecognized CSV Type #{row['csv_type'].inspect}"
        end

        if match['always_review']
          needs_review = true
          account_code = nil
          description = row['clean_description']
          custom_note = match['review_note'].to_s.strip
          notes << if custom_note.empty?
            "Flagged always_review (#{match['rule_source']}); verify account and description"
          else
            custom_note
          end
        elsif match['matched']
          account_code = match['account_code']
          description = match['description'].to_s.empty? ? row['clean_description'] : match['description']
          if match['review_description']
            needs_review = true
            custom_note = match['review_note'].to_s.strip
            notes << if custom_note.empty?
              "Review description for '#{row['clean_description']}' (account '#{account_code}')"
            else
              custom_note
            end
          end
        else
          needs_review = true
          account_code = nil
          description = row['clean_description']
          cat_note = row['csv_category'].empty? ? '' : " (CSV category: #{row['csv_category']})"
          notes << "Unmatched payee '#{row['clean_description']}'#{cat_note}"
        end

        receipts, candidate_receipts = resolve_receipts(
          row:           row,
          description:   description,
          template:      match['receipt'],
          receipt_index: receipt_index,
          notes:         notes
        )
        needs_review = true unless candidate_receipts.empty?

        entry = {
          'csv_row'           => row['csv_row'],
          'date'              => row['date'],
          'post_date'         => row['post_date'],
          'statement'         => statement_label,
          'amount'            => row['amount'],
          'csv_type'          => row['csv_type'],
          'csv_category'      => row['csv_category'],
          'raw_description'   => row['raw_description'],
          'clean_description' => row['clean_description'],
          'memo'              => row['memo'],
          'account_code'      => account_code,
          'description'       => description,
          'receipts'          => receipts,
          'needs_review'      => needs_review,
          'review_note'       => notes.join('; '),
        }
        entry['rule_source'] = match['rule_source'] if match['rule_source']
        entry['candidate_receipts'] = candidate_receipts unless candidate_receipts.empty?
        entry
      end

      private def resolve_receipts(row:, description:, template:, receipt_index:, notes:)
        receipts = []
        candidates = []

        if template && @receipts_dir
          year = row['date'][0, 4]
          expanded = template.gsub('%{year}', year)
          if File.file?(File.join(@receipts_dir, expanded))
            receipts << expanded
          else
            notes << "Expected template receipt not found: #{expanded}"
          end
        end

        if receipts.empty? && !receipt_index.empty?
          matches = find_matching_receipts(row, description, receipt_index)
          if matches.size == 1
            receipts << matches.first
          elsif matches.size > 1
            candidates = matches
            notes << "Multiple candidate receipts: #{matches.join(', ')}"
          end
        end

        [receipts, candidates]
      end

      private def index_receipts(receipts_dir)
        base = File.expand_path(receipts_dir)
        Dir.glob(File.join(base, '**', '*')).select { |path| File.file?(path) }.sort.map do |path|
          rel = path.delete_prefix("#{base}/")
          date_match = /(\d{4}-\d{2}-\d{2})/.match(File.basename(rel))
          {
            'rel_path' => rel,
            'date'     => date_match ? safe_iso_date(date_match[1]) : nil,
            'tokens'   => tokenize(rel),
          }
        end
      end

      private def safe_iso_date(str)
        Date.iso8601(str)
      rescue Date::Error
        nil
      end

      private def find_matching_receipts(row, description, receipt_index)
        tx_date = Date.iso8601(row['date'])
        tx_tokens = tokenize("#{row['clean_description']} #{description}")
        return [] if tx_tokens.empty?

        receipt_index.filter_map do |rec|
          next unless rec['date']
          next if (rec['date'] - tx_date).abs > RECEIPT_DATE_WINDOW_DAYS
          next unless rec['tokens'].intersect?(tx_tokens)

          rec['rel_path']
        end
      end

      private def tokenize(text)
        text.to_s.downcase.scan(/[a-z0-9]{3,}/).uniq - RECEIPT_STOPWORDS
      end

      private def sum_amounts(rows, key: 'amount')
        total = rows.reduce(BigDecimal('0')) { |acc, row| acc + BigDecimal(row[key]) }
        Automation.format_amount(total)
      end

      private def build_payload(all_rows:, payments:, out_of_period:, entries:)
        auto_matched = entries.count { |e| !e['needs_review'] }
        needs_review = entries.count { |e| e['needs_review'] }

        {
          'metadata'      => {
            'source_csv'             => @csv_path,
            'account_code'           => @account_code,
            'short_name'             => @short_name,
            'title'                  => @title,
            'debit_or_credit'        => @debit_or_credit,
            'closing_day'            => @closing_day,
            'start_date'             => @start_date&.iso8601,
            'end_date'               => @end_date&.iso8601,
            'total_csv_rows'         => all_rows.size,
            'excluded_payment_count' => payments.size,
            'excluded_payment_sum'   => sum_amounts(payments, key: 'raw_amount'),
            'out_of_period_count'    => out_of_period.size,
            'included_count'         => entries.size,
            'included_amount_sum'    => sum_amounts(entries),
            'auto_matched_count'     => auto_matched,
            'needs_review_count'     => needs_review,
          },
          'out_of_period' => out_of_period,
          'entries'       => entries,
        }
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = { debit_or_credit: 'debit', rules: [] }
  parser = OptionParser.new do |opts|
    opts.banner = 'Usage: csv_to_staging_json.rb --csv FILE --output FILE ' \
      '--account-code CODE --short-name NAME --title TITLE [options]'
    opts.on('--csv FILE', 'Bank/credit-card CSV file (required)') { |v| options[:csv] = v }
    opts.on('--output FILE', 'Destination staging JSON file (required)') { |v| options[:output] = v }
    opts.on('--account-code CODE', 'Journal @account_code, e.g. cc.ink (required)') do |v|
      options[:account_code] = v
    end
    opts.on('--short-name NAME', 'Journal @short_name, e.g. ink_visa (required)') do |v|
      options[:short_name] = v
    end
    opts.on('--title TITLE', 'Journal @title (required)') { |v| options[:title] = v }
    opts.on('--debit-or-credit SIDE', %w[debit credit], 'Journal side (default: debit)') do |v|
      options[:debit_or_credit] = v
    end
    opts.on('--chart FILE', 'Chart of accounts (.txt/.json/.yaml) for period dates') do |v|
      options[:chart] = v
    end
    opts.on('--start-date YYYY-MM-DD', 'Override period start date') { |v| options[:start_date] = v }
    opts.on('--end-date YYYY-MM-DD', 'Override period end date') { |v| options[:end_date] = v }
    opts.on('--rules FILE', 'YAML payee rules file (repeatable; later files override earlier)') do |v|
      options[:rules] << v
    end
    opts.on('--receipts-dir DIR', 'Optional receipts directory for automatic matching') do |v|
      options[:receipts_dir] = v
    end
    opts.on('--closing-day DAY', Integer, 'Statement closing day of month (e.g. 21)') do |v|
      options[:closing_day] = v
    end
  end
  parser.parse!

  missing = %i[csv output account_code short_name title].select { |key| options[key].nil? }
  unless missing.empty?
    warn "Missing required option(s): #{missing.map { |k| "--#{k.to_s.tr('_', '-')}" }.join(', ')}"
    warn parser
    exit 1
  end

  payload = RockBooks::Automation::CsvToStagingJson.new(
    csv_path:        options[:csv],
    account_code:    options[:account_code],
    short_name:      options[:short_name],
    title:           options[:title],
    debit_or_credit: options[:debit_or_credit],
    chart_path:      options[:chart],
    start_date:      options[:start_date],
    end_date:        options[:end_date],
    rules_paths:     options[:rules],
    receipts_dir:    options[:receipts_dir],
    closing_day:     options[:closing_day]
  ).call

  FileUtils.mkdir_p(File.dirname(options[:output]))
  File.write(options[:output], "#{JSON.pretty_generate(payload)}\n")

  meta = payload['metadata']
  puts "Wrote #{options[:output]}"
  puts "  CSV rows:          #{meta['total_csv_rows']}"
  puts "  Excluded payments: #{meta['excluded_payment_count']} (sum #{meta['excluded_payment_sum']})"
  puts "  Out of period:     #{meta['out_of_period_count']}"
  puts "  Included entries:  #{meta['included_count']} (sum #{meta['included_amount_sum']})"
  puts "  Auto-matched:      #{meta['auto_matched_count']}"
  puts "  Needs review:      #{meta['needs_review_count']}"
end
