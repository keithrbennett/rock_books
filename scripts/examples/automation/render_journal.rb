#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'optparse'
require_relative 'lib/csv_automation'

module RockBooks
  module Automation
    # Verifies an enriched staging JSON file against the original CSV (and optional
    # chart of accounts / receipts directory), then renders a canonical RockBooks
    # plain-text journal (.txt) with full YYYY-MM-DD dates via RockBooks::Text::Writer.
    class JournalRenderer
      PAYMENT_NOTE = "\n# Payments should not be recorded here, they are recorded in the checking journal.\n"

      class VerificationError < StandardError; end

      def initialize(staging_path:, csv_path:, chart_path: nil, receipts_dir: nil, strict: false)
        @staging_path = staging_path
        @csv_path = csv_path
        @chart_path = chart_path
        @receipts_dir = receipts_dir
        @strict = strict
      end

      def call
        staging = JSON.parse(File.read(@staging_path, encoding: 'UTF-8'))
        meta = staging.fetch('metadata')
        entries = staging.fetch('entries')
        out_of_period = staging['out_of_period'] || []
        chart = @chart_path ? Automation.load_chart_of_accounts(@chart_path) : nil

        errors = []
        verify_csv_fidelity(meta: meta, entries: entries, out_of_period: out_of_period,
          chart: chart, errors: errors)
        verify_entries(meta: meta, entries: entries, chart: chart, errors: errors)

        raise VerificationError, format_errors(errors) unless errors.empty?

        journal = build_journal(meta: meta, entries: entries)
        text = RockBooks::Text::Writer.format_journal(journal)

        # Round-trip check with the real RockBooks parser when a chart is available.
        RockBooks::Text::JournalParser.parse_string(chart, text) if chart

        {
          'text'        => text,
          'entry_count' => entries.size,
          'amount_sum'  => sum_amounts(entries),
          'todo_count'  => entries.count { |e| e['needs_review'] },
        }
      end

      private def verify_csv_fidelity(meta:, entries:, out_of_period:, chart:, errors:)
        debit_or_credit = meta['debit_or_credit'] || 'debit'
        csv_rows = Automation.parse_csv_rows(@csv_path, debit_or_credit: debit_or_credit)
        payments, non_payments = csv_rows.partition { |row| row['csv_type'] == 'Payment' }

        start_date = resolve_date(meta['start_date']) || chart&.start_date
        end_date = resolve_date(meta['end_date']) || chart&.end_date

        expected_in_period, expected_out = if start_date && end_date
          non_payments.partition do |row|
            Date.iso8601(row['date']).between?(start_date, end_date)
          end
        else
          [non_payments, []]
        end

        total_accounted = entries.size + payments.size + out_of_period.size
        if total_accounted != csv_rows.size
          errors << "Row count mismatch: included (#{entries.size}) + payments (#{payments.size}) + " \
            "out_of_period (#{out_of_period.size}) = #{total_accounted}, expected #{csv_rows.size}."
        end

        if out_of_period.size != expected_out.size
          errors << "Out-of-period row count mismatch: staging has #{out_of_period.size}, " \
            "CSV has #{expected_out.size}."
        end

        expected_tally = expected_in_period.map { |r| [r['date'], r['amount']] }.tally
        actual_tally = entries.map { |e| [e['date'], e['amount']] }.tally
        if expected_tally != actual_tally
          errors << describe_pair_diff(expected_tally, actual_tally)
        end

        expected_sum = sum_amounts(expected_in_period)
        actual_sum = sum_amounts(entries)
        return if expected_sum == actual_sum

        errors << "Amount sum mismatch: staging totals #{actual_sum}, CSV totals #{expected_sum}."
      end

      private def describe_pair_diff(expected, actual)
        diffs = []
        (expected.keys | actual.keys).sort.each do |pair|
          exp_n = expected[pair] || 0
          act_n = actual[pair] || 0
          diffs << "#{pair.inspect} (csv=#{exp_n}, staging=#{act_n})" if exp_n != act_n
        end
        "Transaction (date, amount) mismatch vs CSV: #{diffs.first(10).join(', ')}"
      end

      private def verify_entries(meta:, entries:, chart:, errors:)
        journal_acct = meta['account_code']
        if journal_acct.nil? || journal_acct.to_s.strip.empty?
          errors << 'Missing metadata.account_code.'
        elsif chart && !chart.include?(journal_acct)
          errors << "Journal account_code '#{journal_acct}' does not exist in chart of accounts."
        end

        entries.each_with_index do |entry, idx|
          label = "entries[#{idx}] (csv_row #{entry['csv_row']}, #{entry['date']} #{entry['amount']})"
          verify_single_entry(entry, label: label, journal_acct: journal_acct, chart: chart, errors: errors)
        end
      end

      private def verify_single_entry(entry, label:, journal_acct:, chart:, errors:)
        if @strict && entry['needs_review']
          errors << "#{label}: still marked needs_review (#{entry['review_note']})."
        end

        unless Automation::ISO_DATE_REGEX.match?(entry['date'].to_s)
          errors << "#{label}: invalid ISO date #{entry['date'].inspect}."
        end

        if chart && Automation::ISO_DATE_REGEX.match?(entry['date'].to_s)
          date = Date.iso8601(entry['date'])
          unless chart.included_in_period?(date)
            errors << "#{label}: date #{date} outside chart period #{chart.start_date}..#{chart.end_date}."
          end
        end

        unless Automation::CANONICAL_AMOUNT_REGEX.match?(entry['amount'].to_s)
          errors << "#{label}: invalid canonical two-decimal amount #{entry['amount'].inspect}."
        end

        acct = entry['account_code'].to_s.strip
        if acct.empty?
          errors << "#{label}: missing account_code."
        elsif acct == journal_acct
          errors << "#{label}: account_code '#{acct}' matches the journal's own account_code."
        elsif chart && !chart.include?(acct)
          errors << "#{label}: account_code '#{acct}' is not in chart of accounts."
        end

        verify_description(entry['description'].to_s, label: label, errors: errors)
        verify_receipts(entry['receipts'] || [], label: label, errors: errors)
      end

      private def verify_description(description, label:, errors:)
        return if description.empty?

        if description.include?("\r") || description.end_with?("\n")
          errors << "#{label}: description contains carriage return or trailing newline."
          return
        end

        description.split("\n", -1).each do |line|
          reason = RockBooks::Text::Writer.invalid_description_line_reason(line)
          errors << "#{label}: invalid description line (#{reason}): #{line.inspect}." if reason
        end
      end

      private def verify_receipts(receipts, label:, errors:)
        return unless @receipts_dir

        receipts.each do |rel_path|
          full_path = File.join(@receipts_dir, rel_path)
          errors << "#{label}: receipt not found at '#{full_path}'." unless File.file?(full_path)
        end
      end

      private def build_journal(meta:, entries:)
        items = [RockBooks::TextBlock.new(PAYMENT_NOTE)]
        current_statement = nil

        entries.each do |entry|
          statement = entry['statement'].to_s.strip
          if !statement.empty? && statement != current_statement
            items << RockBooks::TextBlock.new("\n#{Automation.divider_line(statement)}\n")
            current_statement = statement
          end

          comment_lines = ['']
          if entry['needs_review']
            note = entry['review_note'].to_s.strip
            note = 'Review account code and description' if note.empty?
            note.lines(chomp: true).each { |l| comment_lines << "# TODO: #{l}" }
          end
          items << RockBooks::TextBlock.from_lines(comment_lines)

          amount_bd = BigDecimal(entry['amount'])
          items << RockBooks::JournalEntry.new(
            date:        Date.iso8601(entry['date']),
            total:       amount_bd,
            lines:       [RockBooks::EntryLine.new(account_code: entry['account_code'], amount: amount_bd)],
            description: entry['description'].to_s,
            receipts:    Array(entry['receipts'])
          )
        end

        RockBooks::Journal.new(
          doc_type:        'journal',
          text_file_name:  "#{meta['short_name']}.txt",
          title:           meta.fetch('title'),
          short_name:      meta.fetch('short_name'),
          account_code:    meta.fetch('account_code'),
          debit_or_credit: meta.fetch('debit_or_credit', 'debit').to_sym,
          items:           items
        )
      end

      private def resolve_date(value)
        return nil if value.nil? || value.to_s.strip.empty?

        Date.iso8601(value.to_s.strip)
      end

      private def sum_amounts(rows)
        total = rows.reduce(BigDecimal('0')) { |acc, row| acc + BigDecimal(row['amount']) }
        Automation.format_amount(total)
      end

      private def format_errors(errors)
        "Verification failed with #{errors.size} error(s):\n" + errors.map { |e| "  - #{e}" }.join("\n")
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = { strict: false }
  parser = OptionParser.new do |opts|
    opts.banner = 'Usage: render_journal.rb --staging FILE --csv FILE --output FILE [options]'
    opts.on('--staging FILE', 'Enriched staging JSON file (required)') { |v| options[:staging] = v }
    opts.on('--csv FILE', 'Original bank/credit-card CSV file for reconciliation (required)') do |v|
      options[:csv] = v
    end
    opts.on('--output FILE', 'Destination RockBooks journal .txt file (required)') do |v|
      options[:output] = v
    end
    opts.on('--chart FILE', 'Chart of accounts (.txt/.json/.yaml) for validation') { |v| options[:chart] = v }
    opts.on('--receipts-dir DIR', 'Receipts directory to verify Receipt: paths exist') do |v|
      options[:receipts_dir] = v
    end
    opts.on('--strict', 'Fail if any entry is still marked needs_review') { options[:strict] = true }
  end
  parser.parse!

  missing = %i[staging csv output].select { |key| options[key].nil? }
  unless missing.empty?
    warn "Missing required option(s): #{missing.map { |k| "--#{k}" }.join(', ')}"
    warn parser
    exit 1
  end

  begin
    result = RockBooks::Automation::JournalRenderer.new(
      staging_path: options[:staging],
      csv_path:     options[:csv],
      chart_path:   options[:chart],
      receipts_dir: options[:receipts_dir],
      strict:       options[:strict]
    ).call
  rescue RockBooks::Automation::JournalRenderer::VerificationError, RockBooks::Error => e
    warn e.message
    exit 1
  end

  FileUtils.mkdir_p(File.dirname(options[:output]))
  File.write(options[:output], result['text'])

  puts "Wrote #{options[:output]}"
  puts "  Entries written: #{result['entry_count']}"
  puts "  Net total:       #{result['amount_sum']}"
  puts "  # TODO items:    #{result['todo_count']}"
end
