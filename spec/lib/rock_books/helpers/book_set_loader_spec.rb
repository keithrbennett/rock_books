# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require 'ostruct'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'
require_relative '../../../../lib/rock_books/reports/book_set_reporter'

RSpec.describe RockBooks::BookSetLoader do
  let(:sample_input_dir)   do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_receipt_dir) { File.expand_path('../../../../sample_data/minimal/receipts', __dir__) }

  def build_run_options(input_dir:, output_dir:, receipt_dir: sample_receipt_dir)
    OpenStruct.new(
      input_dir:         input_dir,
      output_dir:        output_dir,
      receipt_dir:       receipt_dir,
      extra_output_line: true,
      do_receipts:       true
    )
  end

  it 'loads a valid book set and supports BookSet queries and BookSetReporter.all_reports' do
    Dir.mktmpdir do |out_dir|
      opts = build_run_options(input_dir: sample_input_dir, output_dir: out_dir)
      book_set = described_class.load(opts)

      expect(book_set).to be_a(RockBooks::BookSet)
      expect(described_class.load(sample_input_dir)).to eq(book_set)
      expect(book_set.chart_of_accounts.entity).to eq('XYZ Consulting, Inc.')
      expect(book_set.jnames).to contain_exactly('ck.hsbc.disb', 'general', 'hsbc_visa')
      expect(book_set.all_entries).not_to be_empty
      expect(book_set.all_acct_amounts).not_to be_empty

      reports = RockBooks::BookSetReporter.all_reports(book_set, run_options: opts)
      expect(reports.keys).to contain_exactly(:bs_is, :chart_of_accounts, :journals, :txn_reports,
        :single_accounts, :receipts)
    end
  end

  it 'sorts the entries once per order, sharing frozen arrays with the report data' do
    Dir.mktmpdir do |out_dir|
      opts = build_run_options(input_dir: sample_input_dir, output_dir: out_dir)
      book_set = described_class.load(opts)
      allow(RockBooks::ExpandedEntry).to receive(:sorted_by_date).and_call_original
      allow(RockBooks::ExpandedEntry).to receive(:sorted_by_amount_descending).and_call_original

      expect(book_set.all_entries).to be_frozen
      expect(book_set.all_entries_by_amount).to be_frozen
      expect(book_set.all_entries_by_amount).to match_array(book_set.all_entries)
      expect(book_set.all_acct_amounts).not_to be_empty
      reports = RockBooks::BookSetReporter.all_reports(book_set, run_options: opts)

      expect(RockBooks::ExpandedEntry).to have_received(:sorted_by_date).once
      expect(RockBooks::ExpandedEntry).to have_received(:sorted_by_amount_descending).once
      by_date = reports[:txn_reports][:by_date]
      by_amount = reports[:txn_reports][:by_amount]
      expect(by_date[:entries]).to equal(book_set.all_entries)
      expect(by_amount[:entries]).to equal(book_set.all_entries_by_amount)
      expect(by_amount[:totals].keys).to eq(by_date[:totals].keys)
    end
  end

  it 'reads each input file only once when loading' do
    Dir.mktmpdir do |out_dir|
      opts = build_run_options(input_dir: sample_input_dir, output_dir: out_dir)
      input_files = Dir[File.join(sample_input_dir, '*.txt')]
      allow(File).to receive(:binread).and_call_original

      described_class.load(opts)

      input_files.each do |filespec|
        expect(File).to have_received(:binread).with(filespec, any_args).once
      end
    end
  end

  it 'raises RockBooks::Error when chart of accounts is missing' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'j.txt'), "@doc_type: journal\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /Chart of accounts file not found/)
    end
  end

  it 'raises RockBooks::Error when more than one chart of accounts exists' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'c1.txt'), "@doc_type: chart_of_accounts\n")
      File.write(File.join(dir, 'c2.txt'), "@doc_type: chart_of_accounts\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /Expected only 1 chart of accounts/)
    end
  end

  it 'raises RockBooks::Error (not NameError) when no journal files exist' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
      CHART
      File.write(File.join(dir, 'unrelated.txt'), "no doc type header\n")
      opts = build_run_options(input_dir: dir, output_dir: dir)

      expect do
        described_class.load(opts)
      end.to raise_error(RockBooks::Error, /No journal files found in directory/)
    end
  end

  it 'raises RockBooks::Error on duplicate or missing journal short_name or title' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
      CHART
      opts = build_run_options(input_dir: dir, output_dir: dir)

      File.write(File.join(dir, 'j1.txt'),
        "@doc_type: journal\n@title: J1\n@short_name: Visa\n@account_code: ck\n")
      File.write(File.join(dir, 'j2.txt'),
        "@doc_type: journal\n@title: J2\n@short_name: visa\n@account_code: ck\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /Duplicate journal @short_name 'visa'/)

      File.delete(File.join(dir, 'j2.txt'))
      File.write(File.join(dir, 'j1.txt'), "@doc_type: journal\n@title: J1\n@account_code: ck\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /missing a required @short_name/)

      File.write(File.join(dir, 'j1.txt'), "  @doc_type:journal\n@short_name: j1\n@account_code: ck\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /missing a required @title/)

      File.write(File.join(dir, 'j1.txt'),
        "@doc_type: journal\n@title: J1\n@short_name: Index\n@account_code: ck\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /conflicts with a built-in report name/)

      File.write(File.join(dir, 'j1.txt'),
        "@doc_type: journal\n@title: J1\n@short_name: chart_of_accounts\n@account_code: ck\n")
      expect { described_class.load(opts) }
        .to raise_error(RockBooks::Error, /conflicts with a built-in report name/)
    end
  end

  it 'raises RockBooks::Error on case-insensitive duplicate document file names' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
      CHART
      File.write(File.join(dir, 'j.txt'),
        "@doc_type: journal\n@title: J1\n@short_name: j1\n@account_code: ck\n")
      File.write(File.join(dir, 'J.txt'),
        "@doc_type: journal\n@title: J2\n@short_name: j2\n@account_code: ck\n")
      skip 'filesystem is case-insensitive' unless Dir[File.join(dir, '*.txt')].size == 3

      opts = build_run_options(input_dir: dir, output_dir: dir)
      expect { described_class.load(opts) }.to raise_error(
        RockBooks::Error,
        /Duplicate document text_file_name 'j\.txt' \(conflicts with 'J\.txt'\)/
      )
    end
  end

  it 'reports the errors of all files together, without reporting the consequences of chart errors' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'chart.txt'), <<~CHART)
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-02-30
        @end_date: 2020-12-31
        ck Z Checking
        rent E Rent
      CHART
      File.write(File.join(dir, 'j1.txt'), <<~JOURNAL)
        @doc_type: journal
        @title: J1
        @short_name: bad/name
        @account_code: ck
        2020-02-30 1.00 rent
        2020-03-01 1.00 rent
      JOURNAL
      File.write(File.join(dir, 'j2.txt'), "@doc_type: journal\n@account_code: ck\n2020-03-01 1.00 nosuch\n")

      expect { described_class.load(build_run_options(input_dir: dir, output_dir: dir)) }
        .to raise_error(RockBooks::MultipleErrors) { |error|
          expect(error.errors.map(&:message)).to match([
            /Invalid date '2020-02-30' in chart.*line 4/,
            /Account type of Z.*line 6/,
            %r{short_name 'bad/name'.*j1\.txt.*line 3},
            /Date string was '2020-02-30'.*j1\.txt.*line 5/,
            /'nosuch' in journal '\(untitled\)' in '.*j2\.txt', line #3/,
            /j2\.txt\) is missing a required @short_name/,
            /j2\.txt\) is missing a required @title/,
          ])
        }
    end
  end

  describe 'consequences of errors' do
    let(:chart) do
      <<~CHART
        @doc_type: chart_of_accounts
        @title: Test Chart
        @entity: Test Corp
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck A Checking
        rent E Rent
      CHART
    end

    def load_errors(files)
      Dir.mktmpdir do |dir|
        files.each { |name, content| File.write(File.join(dir, name), content) }
        described_class.load(build_run_options(input_dir: dir, output_dir: dir))
        []
      rescue RockBooks::Error => e
        e.errors.map(&:message)
      end
    end

    describe 'document types' do
      let(:journal) do
        "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n2020-05-01 1.00 rent\n"
      end

      it 'reports every file whose @doc_type is not valid, with its line number' do
        files = { 'chart.txt' => chart, 'j.txt' => journal }
        ['jornal', 'generaljournal', 'Journal', 'journal # comment', ''].each_with_index do |type, index|
          files["x#{index}.txt"] = "# comment\n@doc_type: #{type}\n"
        end
        expect(load_errors(files)).to match([
          /Invalid @doc_type value 'jornal' in '.*x0\.txt' \(line 2\).*accounts, journal, general_journal/,
          /'generaljournal' in '.*x1\.txt'/,
          /'Journal' in '.*x2\.txt'/,
          /'journal # comment' in '.*x3\.txt'/,
          /'' in '.*x4\.txt'/,
        ])
      end

      it 'reports a malformed @doc_type directive' do
        [
          '@doc_type journal', '@doc_type : journal', '@Doc_Type: journal', 'doc_type: journal',
          '@doctype: journal', '@doc-type: journal', '@doc type: journal', '@DocType journal',
          '@doc type journal', '@document type general_journal', '@doc type chart_of_accounts',
          '@doc_typ: journal', '@doc_tpye: journal', '@doc_tyep: journal', '@document_type: journal'
        ].each do |line|
          expect(load_errors('chart.txt' => chart, 'j.txt' => journal, 'x.txt' => "\n  #{line}\n"))
            .to match([/Malformed directive '#{line}' in '.*x\.txt' \(line 2\)/]), line
        end
      end

      it 'ignores files that do not specify a @doc_type' do
        notes = "Ask about the doc_type of this.\n# @doc_type: jornal\n@doc_types: none\n" \
          "Doc type is optional.\ndoc_type is optional.\n@doc type is discussed here.\n" \
          "@doc type journal is the usual one.\n@docs: none\n"
        expect(load_errors('chart.txt' => chart, 'j.txt' => journal, 'n.txt' => notes, 'e.txt' => ''))
          .to eq([])
      end

      it 'reports every invalid or malformed @doc_type line of a file, once each' do
        other = journal.sub('@short_name: j', '@short_name: other')
        expect(load_errors('chart.txt' => chart, 'j.txt' => journal,
          'x.txt' => "@doc_type journal\n@doc_type: jornal\n"))
          .to match([/Malformed.*line 1/, /'jornal'.*line 2/])
        ['@doc_type journal', '@doc_type: jornal'].each do |line|
          expect(load_errors('chart.txt' => chart, 'j.txt' => journal, 'x.txt' => "#{line}\n#{other}"))
            .to include(match(/x\.txt' \(line 1\)/)), line
          expect(load_errors('chart.txt' => "#{chart}#{line}\n", 'j.txt' => journal))
            .to include(match(/chart\.txt' \(line 8\)/)), line
        end
      end

      it 'recognizes a @doc_type preceded by a byte order mark' do
        expect(load_errors('chart.txt' => "\uFEFF#{chart}", 'j.txt' => "\uFEFF#{journal}")).to eq([])
        expect(load_errors('chart.txt' => chart, 'j.txt' => journal, 'x.txt' => "\uFEFF@doc_type: jornal\n"))
          .to match([/'jornal'/])
      end

      it 'reports every file that is not valid UTF-8' do
        utf16 = "\uFEFF#{journal}".encode('UTF-16LE').b
        utf16_without_mark = journal.encode('UTF-16LE').b
        expect(load_errors('chart.txt' => chart, 'a.txt' => utf16, 'b.txt' => "caf\xE9\n".b,
          'c.txt' => utf16_without_mark))
          .to match(%w[a b c].map { |name| /#{name}\.txt' is not valid UTF-8/ })
      end

      it 'reports an invalid type along with the errors in other files' do
        expect(load_errors('chart.txt' => chart, 'j.txt' => "#{journal}2020-05-02 1.00 nosuch\n",
          'x.txt' => "@doc_type: jornal\n")).to match([/'jornal'/, /'nosuch'/])
        expect(load_errors('chart.txt' => chart.sub('chart_of', 'chart_for'), 'j.txt' => journal))
          .to match([/'chart_for_accounts'/, /Chart of accounts file not found/])
      end
    end

    it 'does not validate a rejected @short_name further' do
      journal = "@doc_type: journal\n@title: J\n@short_name: bad/name\n@account_code: ck\n"
      expect(load_errors('chart.txt' => chart, 'j1.txt' => journal, 'j2.txt' => journal))
        .to match([/short_name 'bad.name'.*j1/, /short_name 'bad.name'.*j2/])

      late = "@doc_type: journal\n@title: J\n@account_code: ck\n2020-05-01 1.00 rent\n@short_name: index\n"
      expect(load_errors('chart.txt' => chart, 'j1.txt' => late)).to match([/must appear before/])
    end

    it 'does not report a value as missing when its directive is malformed' do
      lines = ['@doc_type: journal', '@title: J', '@short_name: j', '@account_code: ck',
        '2020-05-01 1.00 rent']
      { 1 => ['@title J', '@Title: J'], 2 => ['@short_name j', '@Short_Name: j', 'short_name: j'],
        3 => ['@account_code ck', '@Account_Code: ck', 'account_code: ck'] }.each do |index, malformed_lines|
        malformed_lines.each do |malformed|
          journal = lines.dup.tap { |copy| copy[index] = malformed }.join("\n")
          expect(load_errors('chart.txt' => chart, 'j1.txt' => journal))
            .to match([/(Malformed|Unrecognized) directive '#{malformed}'/]), malformed
        end
      end
    end

    it 'does not report every account code when the chart has no accounts' do
      journal = "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n2020-05-01 1.00 rent\n"
      expect(load_errors('chart.txt' => chart.lines[0..-3].join, 'j1.txt' => journal))
        .to match([/lacks required fields: accounts/])
      expect(load_errors('chart.txt' => chart.sub('ck A', 'ck Z'), 'j1.txt' => journal))
        .to match([/Account type of Z/])
    end

    it 'reports unusable chart dates once, not for every entry' do
      journal = "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n" \
        "2020-05-01 1.00 rent\n2020-05-02 1.00 rent\n"
      inverted = chart.sub('2020-01-01', '2021-01-01')
      expect(load_errors('chart.txt' => inverted, 'j1.txt' => journal))
        .to match([/chart\.txt' has a start date \(2021-01-01\) later than its end date \(2020-12-31\)/])

      both_invalid = chart.sub('2020-01-01', '2020-02-30').sub('2020-12-31', '2020-12-32')
      expect(load_errors('chart.txt' => both_invalid, 'j1.txt' => journal))
        .to match([/Invalid date '2020-02-30'/, /Invalid date '2020-12-32'/])
    end

    it 'checks dates against the valid bound when the other is invalid' do
      journal = "@doc_type: journal\n@title: J\n@short_name: j\n@account_code: ck\n2021-05-01 1.00 rent\n"
      expect(load_errors('chart.txt' => chart.sub('2020-01-01', '2020-02-30'), 'j1.txt' => journal))
        .to match([/Invalid date '2020-02-30'/, /2021-05-01 is not.*period of \(unknown\) to 2020-12-31/])
    end
  end

  describe 'canonical JSON and YAML file inputs' do
    let(:sample_book_set) { described_class.load(sample_input_dir) }

    it 'loads .json, .yaml, and .yml files (both documents and data content) and accepts options objects' do
      Dir.mktmpdir do |dir|
        json_path = File.join(dir, 'books.json')
        yaml_path = File.join(dir, 'books.yaml')
        yml_path = File.join(dir, 'books.YML')
        File.write(json_path, sample_book_set.to_json(content: 'documents'))
        File.write(yaml_path, sample_book_set.to_yaml(content: 'documents'))
        File.write(yml_path, sample_book_set.to_yaml(content: 'data'))

        expect(described_class.load(json_path)).to eq(sample_book_set)
        expect(described_class.load(build_run_options(input_dir: yaml_path, output_dir: dir)))
          .to eq(sample_book_set)

        data_loaded = described_class.load(yml_path)
        expect(data_loaded.chart_of_accounts.accounts).to eq(sample_book_set.chart_of_accounts.accounts)
        expect(data_loaded.journals.map(&:entries)).to eq(sample_book_set.journals.map(&:entries))
      end
    end

    it 'forwards stderr: to DataLoader for own-account warnings' do
      Dir.mktmpdir do |dir|
        json_path = File.join(dir, 'warn.json')
        File.write(json_path, JSON.pretty_generate(
          'rockbooks_format_version' => 1,
          'content'                  => 'data',
          'chart_of_accounts'        => {
            'doc_type'   => 'chart_of_accounts',
            'title'      => 'Chart',
            'entity'     => 'Test Corp',
            'start_date' => '2020-01-01',
            'end_date'   => '2020-12-31',
            'accounts'   => [{ 'code' => 'ck', 'type' => 'asset', 'name' => 'Checking' }],
          },
          'journals'                 => [
            {
              'doc_type'        => 'journal',
              'title'           => 'Checking',
              'short_name'      => 'ck',
              'account_code'    => 'ck',
              'debit_or_credit' => 'credit',
              'entries'         => [
                {
                  'date'        => '2020-05-01',
                  'total'       => '10.00',
                  'lines'       => [{ 'account_code' => 'ck', 'amount' => '10.00' }],
                  'description' => 'Transfer to self',
                },
              ],
            },
          ]
        ))

        err = StringIO.new
        loaded = described_class.load(json_path, stderr: err)
        expect(loaded.journals.size).to eq(1)
        expect(err.string)
          .to include("Warning: Journal 'ck' entry on 2020-05-01 references the journal's own account 'ck'")
      end
    end

    it 'treats a directory named with a .json extension as a text directory' do
      Dir.mktmpdir do |dir|
        json_named_dir = File.join(dir, 'books.json')
        FileUtils.cp_r(sample_input_dir, json_named_dir)
        expect(described_class.load(json_named_dir)).to eq(sample_book_set)
      end
    end

    it 'rejects unsupported regular files, missing paths, invalid input types, and results files' do
      Dir.mktmpdir do |dir|
        txt_file = File.join(dir, 'chart.txt')
        File.write(txt_file, "@doc_type: chart_of_accounts\n")
        expect { described_class.load(txt_file) }
          .to raise_error(RockBooks::Error, /must be a \.json, \.yaml, or \.yml file/)

        results_file = File.join(dir, 'reports.json')
        File.write(results_file, JSON.pretty_generate(
          'rockbooks_format_version' => 1,
          'content'                  => 'results',
          'chart_of_accounts'        => {},
          'journals'                 => [],
          'results'                  => {}
        ))
        expect { described_class.load(results_file) }
          .to raise_error(RockBooks::Error, /Unsupported content 'results'/)

        expect { described_class.load(File.join(dir, 'does_not_exist')) }
          .to raise_error(RockBooks::Error, /Input path .* does not exist/)
        expect { described_class.load('') }
          .to raise_error(RockBooks::Error, /must be a non-empty String/)
        expect { described_class.load(nil) }
          .to raise_error(RockBooks::Error, /must be a non-empty String/)
        expect { described_class.load("bad\0path") }
          .to raise_error(RockBooks::Error, /contains a null byte/)
      end
    end
  end
end
