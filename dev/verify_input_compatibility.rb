#!/usr/bin/env ruby
# frozen_string_literal: true

# Standalone compatibility & round-trip verification script for RockBooks.
# Never modifies any files in the target input directory.
#
# Usage:
#   # Capture a deterministic baseline snapshot (works on both pre-refactor main and Stage 2):
#   ruby dev/verify_input_compatibility.rb dump <input_dir> [receipt_dir] > /tmp/snapshot.json
#
#   # Verify full text -> JSON -> YAML -> data -> regenerated text round-trips (Stage 2):
#   ruby dev/verify_input_compatibility.rb round-trip <input_dir>

require 'date'
require 'json'
require 'ostruct'
require 'stringio'
require 'tmpdir'

# Respect an explicit -I <lib_dir> (for example, pointing at a pre-refactor worktree's lib/).
unless $LOAD_PATH.any? { |dir| File.exist?(File.join(dir, 'rock_books.rb')) }
  $LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
end

require 'rock_books'
require 'rock_books/reports/book_set_reporter'

module RockBooks
  module VerifyInputCompatibility
    module_function def normalize_value(value)
      case value
      when BigDecimal
        RockBooks.format_amount(value)
      when Date
        value.iso8601
      when Symbol
        value.to_s
      when Array
        value.map { |elem| normalize_value(elem) }
      when Hash
        value.each_with_object({}) { |(k, v), out| out[k.to_s] = normalize_value(v) }
      else
        value
      end
    end

    module_function def dump_book_set(input_dir, receipt_dir = nil)
      opts = OpenStruct.new(
        input_dir:         input_dir,
        output_dir:        Dir.tmpdir,
        receipt_dir:       receipt_dir,
        extra_output_line: true,
        do_receipts:       !receipt_dir.nil?
      )
      book_set = BookSetLoader.load(opts)
      reports = if book_set.respond_to?(:all_reports)
        book_set.all_reports
      else
        BookSetReporter.all_reports(book_set, run_options: opts)
      end

      chart = book_set.chart_of_accounts
      journals_by_name = book_set.journals.sort_by(&:short_name).each_with_object({}) do |journal, out|
        entries = journal.respond_to?(:expanded_entries) ? journal.expanded_entries : journal.entries
        out[journal.short_name] = {
          'doc_type'          => journal.doc_type,
          'title'             => journal.title,
          'account_code'      => journal.account_code,
          'debit_or_credit'   => journal.debit_or_credit&.to_s,
          'totals_by_account' => journal.totals_by_account.sort.to_h do |code, amt|
            [code, RockBooks.format_amount(amt)]
          end,
          'entries'           => entries.map do |entry|
            notes = if entry.respond_to?(:description_with_receipts)
              entry.description_with_receipts
            else
              entry.description.to_s
            end
            {
              'date'           => entry.date.iso8601,
              'acct_amounts'   => entry.acct_amounts.map do |aa|
                [aa.date.iso8601, aa.code, RockBooks.format_amount(aa.amount)]
              end,
              'receipts'       => entry.receipts,
              'rendered_notes' => notes,
            }
          end,
        }
      end

      bs_is = reports[:bs_is]
      snapshot = {
        'chart_of_accounts' => {
          'doc_type'   => chart.doc_type,
          'title'      => chart.title,
          'entity'     => chart.entity,
          'start_date' => chart.start_date.iso8601,
          'end_date'   => chart.end_date.iso8601,
          'accounts'   => chart.accounts.map { |a| [a.code, a.type.to_s, a.name] },
        },
        'journals'          => journals_by_name,
        'bs_is'             => {
          'bal_sheet' => normalize_value(bs_is.bal_sheet_data),
          'inc_stat'  => normalize_value(bs_is.inc_stat_data),
        },
      }
      snapshot['receipts'] = normalize_value(reports[:receipts]) if reports.key?(:receipts)
      "#{JSON.pretty_generate(snapshot)}\n"
    end

    module_function def verify_round_trip?(input_dir, stdout: $stdout, stderr: $stderr)
      model1 = BookSetLoader.load(input_dir)
      failures = []

      # 1. Documents JSON round-trip
      json1 = model1.to_json
      model_json = Serialization::DataLoader.from_json(json1, stderr: StringIO.new)
      failures << 'documents JSON: reloaded model != original' unless model_json == model1
      failures << 'documents JSON: reloaded to_json != original' unless model_json.to_json == json1

      # 2. Documents YAML round-trip
      yaml1 = model1.to_yaml
      model_yaml = Serialization::DataLoader.from_yaml(yaml1, stderr: StringIO.new)
      failures << 'documents YAML: reloaded model != original' unless model_yaml == model1
      failures << 'documents YAML: reloaded to_yaml != original' unless model_yaml.to_yaml == yaml1

      # 3. Data-only JSON & YAML round-trip
      data_json = model1.to_json(content: 'data')
      model_data = Serialization::DataLoader.from_json(data_json, stderr: StringIO.new)
      if model_data.to_json(content: 'data') != data_json
        failures << 'data JSON: reloaded to_json(content: data) != original'
      end
      if model_data.all_entries != model1.all_entries
        failures << 'data JSON: expanded entries differ from original'
      end

      data_yaml = model1.to_yaml(content: 'data')
      model_data_yaml = Serialization::DataLoader.from_yaml(data_yaml, stderr: StringIO.new)
      if model_data_yaml.to_yaml(content: 'data') != data_yaml
        failures << 'data YAML: reloaded to_yaml(content: data) != original'
      end
      if model_data_yaml.all_entries != model1.all_entries
        failures << 'data YAML: expanded entries differ from original'
      end

      # 4. Regenerated plain-text round-trip (in a temporary directory; never touches input_dir)
      Dir.mktmpdir('rock_books_compat') do |tmp_dir|
        Text::Writer.write_book_set(model1, tmp_dir)
        model_txt = BookSetLoader.load(tmp_dir)
        failures << 'text writer: reparsed model != original' unless model_txt == model1
        failures << 'text writer: reparsed to_json != original' unless model_txt.to_json == json1
      end

      # 5. Chained cross-format round-trip: JSON -> text -> YAML -> text -> JSON
      Dir.mktmpdir('rock_books_chain') do |chain_root|
        txt1_dir = File.join(chain_root, 'txt1')
        txt2_dir = File.join(chain_root, 'txt2')

        Text::Writer.write_book_set(model_json, txt1_dir)
        from_txt1 = BookSetLoader.load(txt1_dir)
        from_yaml_mid = Serialization::DataLoader.from_yaml(from_txt1.to_yaml, stderr: StringIO.new)
        Text::Writer.write_book_set(from_yaml_mid, txt2_dir)
        from_txt2 = BookSetLoader.load(txt2_dir)

        failures << 'chained JSON->text->YAML->text->JSON: model != original' unless from_txt2 == model1
        unless from_txt2.to_json == json1
          failures << 'chained JSON->text->YAML->text->JSON: JSON != original'
        end
      end

      if failures.empty?
        stdout.puts "OK: #{input_dir} (#{model1.chart_of_accounts.accounts.size} accts, " \
          "#{model1.journals.size} journals, #{model1.all_entries.size} entries) " \
          '— all round-trip checks passed.'
        true
      else
        failures.each { |msg| stderr.puts "FAIL: #{msg}" }
        false
      end
    end

    module_function def run(argv, stdout: $stdout, stderr: $stderr)
      command, input_dir, receipt_dir = argv
      case command
      when 'dump'
        unless input_dir && argv.size <= 3
          stderr.puts 'Usage: ruby dev/verify_input_compatibility.rb dump <input_dir> [receipt_dir]'
          return 1
        end
        stdout.write(dump_book_set(input_dir, receipt_dir))
        0
      when 'round-trip'
        unless input_dir && argv.size == 2
          stderr.puts 'Usage: ruby dev/verify_input_compatibility.rb round-trip <input_dir>'
          return 1
        end
        verify_round_trip?(input_dir, stdout: stdout, stderr: stderr) ? 0 : 1
      else
        stderr.puts 'Usage: ruby dev/verify_input_compatibility.rb ' \
          '<dump|round-trip> <input_dir> [receipt_dir]'
        1
      end
    rescue Error => e
      stderr.puts "FAIL: #{e.message}"
      1
    end
  end
end

exit(RockBooks::VerifyInputCompatibility.run(ARGV)) if $PROGRAM_NAME == __FILE__
