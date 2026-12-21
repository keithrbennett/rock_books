# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'stringio'
require 'tmpdir'
require 'yaml'
require_relative '../../../../lib/rock_books'

module RockBooks
  RSpec.describe Serialization::DataLoader do
    let(:sample_input_dir) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
    end
    let(:sample_book_set) { BookSetLoader.load(sample_input_dir) }

    def base_documents_hash
      {
        'rockbooks_format_version' => 1,
        'content'                  => 'documents',
        'chart_of_accounts'        => {
          'doc_type'   => 'chart_of_accounts',
          'title'      => 'Test Chart',
          'entity'     => 'Test Corp',
          'start_date' => '2020-01-01',
          'end_date'   => '2020-12-31',
          'items'      => [
            { 'code' => 'ck', 'type' => 'asset', 'name' => 'Checking' },
            { 'code' => 'cc', 'type' => 'liability', 'name' => 'Credit Card' },
            { 'code' => 'supplies', 'type' => 'expense', 'name' => 'Supplies' },
            { 'code' => 'equity', 'type' => 'equity', 'name' => 'Equity' },
          ],
        },
        'journals'                 => [
          {
            'doc_type'        => 'journal',
            'title'           => 'Checking Journal',
            'short_name'      => 'ck',
            'account_code'    => 'ck',
            'debit_or_credit' => 'debit',
            'items'           => [
              {
                'date'        => '2020-02-01',
                'total'       => '25.00',
                'lines'       => [{ 'account_code' => 'supplies', 'amount' => '25.00' }],
                'description' => 'Paper',
                'receipts'    => ['02/paper.pdf'],
              },
            ],
          },
          {
            'doc_type'   => 'general_journal',
            'title'      => 'General Journal',
            'short_name' => 'gen',
            'items'      => [
              {
                'date'  => '2020-02-02',
                'lines' => [
                  { 'account_code' => 'ck', 'amount' => '100.00' },
                  { 'account_code' => 'equity', 'amount' => '-100.00' },
                ],
              },
            ],
          },
        ],
      }
    end

    def deep_copy(obj)
      JSON.parse(JSON.generate(obj))
    end

    describe 'round-trips on sample_data/minimal' do
      it 'round-trips documents JSON and YAML with model equality and identical canonical output' do
        from_json = described_class.from_json(sample_book_set.to_json)
        expect(from_json).to eq(sample_book_set)
        expect(from_json.to_json).to eq(sample_book_set.to_json)
        expect(from_json.all_entries).to eq(sample_book_set.all_entries)
        expect(from_json.all_acct_amounts).to eq(sample_book_set.all_acct_amounts)

        from_yaml = described_class.from_yaml(sample_book_set.to_yaml)
        expect(from_yaml).to eq(sample_book_set)
        expect(from_yaml.to_yaml).to eq(sample_book_set.to_yaml)
        expect(from_yaml.to_json).to eq(sample_book_set.to_json)
      end

      it 'round-trips data-only JSON and YAML preserving accounts and entries with default filenames' do
        data_json = sample_book_set.to_json(content: 'data')
        data_yaml = sample_book_set.to_yaml(content: 'data')

        from_json = described_class.from_json(data_json)
        from_yaml = described_class.from_yaml(data_yaml)

        expect(from_json).to eq(from_yaml)
        expect(from_json.to_json(content: 'data')).to eq(data_json)
        expect(from_json.to_yaml(content: 'data')).to eq(data_yaml)
        expect(from_json.chart_of_accounts.text_file_name).to eq('chart-of-accounts.txt')
        expect(from_json.journals.map(&:text_file_name)).to eq(
          %w[ck.hsbc.disb.txt general.txt hsbc_visa.txt]
        )
        expect(from_json.chart_of_accounts.items).to eq(sample_book_set.chart_of_accounts.accounts)
        expect(from_json.all_entries).to eq(sample_book_set.all_entries)
      end

      it 'loads .json, .yaml, and .yml files via from_file and rejects unsupported extensions' do
        Dir.mktmpdir do |dir|
          json_path = File.join(dir, 'books.json')
          yaml_path = File.join(dir, 'books.yaml')
          yml_path = File.join(dir, 'books.yml')
          txt_path = File.join(dir, 'books.txt')

          File.write(json_path, "\uFEFF#{sample_book_set.to_json}")
          File.write(yaml_path, sample_book_set.to_yaml)
          File.write(yml_path, sample_book_set.to_yaml(content: 'data'))
          File.write(txt_path, 'plain text')

          expect(described_class.from_file(json_path)).to eq(sample_book_set)
          expect(described_class.from_file(yaml_path)).to eq(sample_book_set)
          expect(described_class.from_file(yml_path).to_json(content: 'data'))
            .to eq(sample_book_set.to_json(content: 'data'))
          expect { described_class.from_file(txt_path) }
            .to raise_error(Error, /Unsupported input file extension '\.txt'/)
          expect { described_class.from_file(File.join(dir, 'nonexistent.txt')) }
            .to raise_error(Error, /Unsupported input file extension '\.txt'/)
          expect { described_class.from_file(File.join(dir, 'nonexistent.json')) }
            .to raise_error(Error, /Cannot read input file '.*nonexistent\.json'/)
        end
      end
    end

    describe 'optional defaults, merging, and normalization' do
      it 'fills default text_file_name and inherits debit_or_credit from chart when omitted' do
        data = deep_copy(base_documents_hash)
        data['journals'][0].delete('debit_or_credit')
        data['journals'][0]['account_code'] = 'cc'

        bs = described_class.from_hash(data)
        expect(bs.chart_of_accounts.text_file_name).to eq('chart-of-accounts.txt')
        expect(bs.journals[0].text_file_name).to eq('ck.txt')
        expect(bs.journals[0].debit_or_credit).to eq(:credit)
        expect(bs.journals[1].entries[0].description).to eq('')
        expect(bs.journals[1].entries[0].receipts).to eq([])
      end

      it 'merges consecutive TextBlocks and normalizes CRLF, blank lines, and trailing newlines' do
        data = deep_copy(base_documents_hash)
        data['chart_of_accounts']['items'].unshift(
          { 'text' => "   \r\n" },
          { 'text' => '# Assets' }
        )
        data['journals'][0]['items'].unshift(
          { 'text' => "\n" },
          { 'text' => "# note\r\n  \r\n" }
        )

        bs = described_class.from_hash(data)
        expect(bs.chart_of_accounts.items.first).to eq(TextBlock.new(text: "\n# Assets\n"))
        expect(bs.journals[0].items.first).to eq(TextBlock.new(text: "\n# note\n\n"))
      end

      it 'emits a warning to stderr on regular journal own-account reference and still loads' do
        data = deep_copy(base_documents_hash)
        data['journals'][0]['items'][0]['lines'][0]['account_code'] = 'ck'
        err = StringIO.new

        bs = described_class.from_hash(data, stderr: err)
        expect(bs.journals[0].totals_by_account['ck']).to eql(ZERO)
        expect(err.string).to match(/Warning: Journal 'ck' entry on 2020-02-01.*'ck'.*net out/)
      end

      it 'does not emit own-account warnings when loading fails with errors' do
        data = deep_copy(base_documents_hash)
        data['journals'][0]['items'][0]['lines'][0]['account_code'] = 'ck'
        data['journals'][0]['items'][0]['total'] = '99.00'
        err = StringIO.new

        expect { described_class.from_hash(data, stderr: err) }
          .to raise_error(TransactionNotBalancedError)
        expect(err.string).to be_empty
      end
    end

    describe 'fail-fast parsing, UTF-8, version, and content checks' do
      it 'rejects invalid UTF-8, NUL bytes, non-strings, and malformed JSON/YAML' do
        expect { described_class.from_json("bad\xFF".b) }.to raise_error(Error, /not valid UTF-8/)
        expect { described_class.from_json("{\0}") }.to raise_error(Error, /not valid UTF-8/)
        expect { described_class.from_json(123) }.to raise_error(Error, /Expected JSON String/)
        expect { described_class.from_json('{bad', source: 'x.json') }
          .to raise_error(Error, /Invalid JSON in 'x\.json'/)
        expect { described_class.from_yaml("a: [1, 2\n", source: 'x.yml') }
          .to raise_error(Error, /Invalid YAML in 'x\.yml'/)
        expect { described_class.from_json('[]') }.to raise_error(Error, /Expected top-level object/)
        expect { described_class.from_yaml('') }.to raise_error(Error, /Expected top-level object/)

        Dir.mktmpdir do |dir|
          bad = File.join(dir, 'bad.json')
          File.binwrite(bad, "caf\xE9".b)
          expect { described_class.from_file(bad) }.to raise_error(Error, /not valid UTF-8/)
        end
      end

      it 'rejects Ruby YAML tags, YAML aliases, and unquoted YAML dates with a quoting hint' do
        expect { described_class.from_yaml("--- !ruby/object:RockBooks::BookSet {}\n") }
          .to raise_error(Error, /Invalid YAML/)

        aliased = "---\na: &ref\n  x: 1\nb: *ref\n"
        expect { described_class.from_yaml(aliased) }.to raise_error(Error, /Invalid YAML/)

        unquoted_date = sample_book_set.to_yaml.sub("start_date: '2018-01-01'", 'start_date: 2018-01-01')
        expect { described_class.from_yaml(unquoted_date) }
          .to raise_error(Error, /Quote ISO dates as strings/)

        dup_key_yaml = sample_book_set.to_yaml.sub(
          "title: Chart of Accounts - 2018\n",
          "title: Chart of Accounts - 2018\n  title: Duplicate\n"
        )
        expect { described_class.from_yaml(dup_key_yaml) }
          .to raise_error(Error, /Invalid YAML.*duplicate key "title" \(line \d+\)/)

        multi_doc = "#{sample_book_set.to_yaml}\n---\nextra: 1\n"
        expect { described_class.from_yaml(multi_doc) }
          .to raise_error(Error, /multiple YAML documents are not supported/)
      end

      it 'rejects symbol keys in from_hash with a clear message' do
        sym_hash = { rockbooks_format_version: 1, content: 'documents' }
        expect { described_class.from_hash(sym_hash) }
          .to raise_error(Error, /keys must be Strings, not Symbols \(at root\)/)

        nested_sym = deep_copy(base_documents_hash)
        nested_sym['journals'][0]['items'][0]['lines'][0] = { account_code: 'supplies', amount: '25.00' }
        expect { described_class.from_hash(nested_sym) }.to raise_error(
          Error,
          /keys must be Strings, not Symbols \(at root\.journals\[0\]\.items\[0\]\.lines\[0\]\)/
        )
      end

      it 'validates rockbooks_format_version and content fail-fast' do
        missing_ver = deep_copy(base_documents_hash).tap { |h| h.delete('rockbooks_format_version') }
        expect { described_class.from_hash(missing_ver) }
          .to raise_error(Error, /Missing required key 'rockbooks_format_version'/)

        ['1', 1.0, true, nil].each do |bad_ver|
          data = deep_copy(base_documents_hash).merge('rockbooks_format_version' => bad_ver)
          expect { described_class.from_hash(data) }
            .to raise_error(Error, /must be exact integer 1/)
        end

        future = deep_copy(base_documents_hash).merge('rockbooks_format_version' => 2)
        expect { described_class.from_hash(future) }
          .to raise_error(Error, /Unsupported rockbooks_format_version 2.*newer version/)

        zero = deep_copy(base_documents_hash).merge('rockbooks_format_version' => 0)
        expect { described_class.from_hash(zero) }
          .to raise_error(Error, /Invalid rockbooks_format_version 0/)

        results = deep_copy(base_documents_hash).merge('content' => 'results')
        expect { described_class.from_hash(results) }
          .to raise_error(Error, /Unsupported content 'results'/)

        unknown = deep_copy(base_documents_hash).merge('content' => 'inputs')
        expect { described_class.from_hash(unknown) }
          .to raise_error(Error, /Invalid content "inputs"/)
      end
    end

    describe 'strict schema, type, balance, and round-trip validation' do
      it 'rejects unknown keys (including date_prefix), explicit nulls, and mode-forbidden keys' do
        data = deep_copy(base_documents_hash)
        data['extra_top'] = 1
        data['chart_of_accounts']['text_file_name'] = nil
        data['journals'][0]['date_prefix'] = '2020-'
        data['journals'][0]['items'][0]['description'] = nil
        data['journals'][1]['account_code'] = 'ck'
        data['journals'][1]['debit_or_credit'] = 'debit'
        data['journals'][1]['items'][0]['total'] = '0.00'

        expect { described_class.from_hash(data) }.to raise_error(MultipleErrors) { |err|
          msgs = err.errors.map(&:message)
          expect(msgs).to include(
            match(/Unknown key 'extra_top' at root/),
            match(/Explicit null value is not allowed at chart_of_accounts\.text_file_name/),
            match(/Key 'date_prefix' is not allowed at journals\[0\]/),
            match(/Explicit null value is not allowed at journals\[0\]\.items\[0\]\.description/),
            match(/Key 'account_code' is not allowed on a general_journal at journals\[1\]/),
            match(/Key 'debit_or_credit' is not allowed on a general_journal at journals\[1\]/),
            match(/Key 'total' is not allowed on a general_journal entry at journals\[1\]\.items\[0\]/)
          )
        }
      end

      it 'rejects text_file_name, items, and text items when content is data without cascading' do
        data = sample_book_set.to_h(content: 'data')
        data['chart_of_accounts']['text_file_name'] = 'chart.txt'
        data['chart_of_accounts']['accounts'] << { 'text' => "\n" }
        data['journals'][0]['items'] = []
        data['journals'][0]['entries'] << { 'text' => "# comment\n" }

        expect { described_class.from_hash(data) }.to raise_error(MultipleErrors) { |err|
          msgs = err.errors.map(&:message)
          expect(msgs.size).to eq(4)
          expect(msgs).to match([
            /Key 'text_file_name' is not allowed at chart_of_accounts when content is 'data'/,
            /Text items are not allowed at chart_of_accounts\.accounts\[\d+\] when content is 'data'/,
            /Key 'items' is not allowed at journals\[0\] when content is 'data'/,
            /Text items are not allowed at journals\[0\]\.entries\[\d+\] when content is 'data'/,
          ])
        }
      end

      it 'allows data-mode short_name matching default chart filename without text_file_name conflict' do
        data = sample_book_set.to_h(content: 'data')
        data['journals'][0]['short_name'] = 'chart-of-accounts'
        loaded = described_class.from_hash(data)
        expect(loaded.journals[0].short_name).to eq('chart-of-accounts')
      end

      it 'rejects numeric amounts, non-canonical amount strings, and -0.00' do
        data = deep_copy(base_documents_hash)
        data['journals'][0]['items'][0]['total'] = 25
        data['journals'][0]['items'][0]['lines'][0]['amount'] = 25.0
        data['journals'][1]['items'][0]['lines'][0]['amount'] = '-0.00'
        data['journals'][1]['items'][0]['lines'][1]['amount'] = '+100.00'

        expect { described_class.from_hash(data) }.to raise_error(MultipleErrors) { |err|
          msgs = err.errors.map(&:message)
          expect(msgs).to include(
            match(/journals\[0\]\.items\[0\]\.total must be a two-decimal string, not Integer.*quote/),
            match(/journals\[0\]\.items\[0\]\.lines\[0\]\.amount.*not Float.*quote/),
            match(/Invalid canonical amount "-0\.00" at journals\[1\]\.items\[0\]\.lines\[0\]\.amount/),
            match(/Invalid canonical amount "\+100\.00" at journals\[1\]\.items\[0\]\.lines\[1\]\.amount/)
          )
        }
      end

      it 'rejects legacy account type letters and mixed-case words' do
        data = deep_copy(base_documents_hash)
        data['chart_of_accounts']['items'][0]['type'] = 'A'
        data['chart_of_accounts']['items'][1]['type'] = 'Liability'

        expect { described_class.from_hash(data) }.to raise_error(MultipleErrors) { |err|
          msgs = err.errors.map(&:message)
          expect(msgs).to include(
            match(/Account type "A" is not valid.*chart_of_accounts\.items\[0\]\.type/),
            match(/Account type "Liability" is not valid.*chart_of_accounts\.items\[1\]\.type/)
          )
        }
      end

      it 'raises TransactionNotBalancedError with signed discrepancy for regular and general entries' do
        # Regular debit journal: line_sum (20) - total (25) = -5.00
        debit_data = deep_copy(base_documents_hash)
        debit_data['journals'][0]['items'][0]['lines'][0]['amount'] = '20.00'
        expect { described_class.from_hash(debit_data) }
          .to raise_error(TransactionNotBalancedError) { |err|
            expect(err.discrepancy).to eql(BigDecimal('-5.00'))
            expect(err.message).to include('journals[0].items[0]')
          }

        # Regular credit journal: total (25) - line_sum (20) = +5.00
        credit_data = deep_copy(base_documents_hash)
        credit_data['journals'][0]['debit_or_credit'] = 'credit'
        credit_data['journals'][0]['items'][0]['lines'][0]['amount'] = '20.00'
        expect { described_class.from_hash(credit_data) }
          .to raise_error(TransactionNotBalancedError) { |err|
            expect(err.discrepancy).to eql(BigDecimal('5.00'))
          }

        # General journal: sum != 0
        gen_data = deep_copy(base_documents_hash)
        gen_data['journals'][1]['items'][0]['lines'][1]['amount'] = '-90.00'
        expect { described_class.from_hash(gen_data) }
          .to raise_error(TransactionNotBalancedError) { |err|
            expect(err.discrepancy).to eql(BigDecimal('10.00'))
            expect(err.message).to include('journals[1].items[0]')
          }
      end

      it 'rejects invalid TextBlock items and mixed text/account keys' do
        data = deep_copy(base_documents_hash)
        data['chart_of_accounts']['items'].unshift(
          { 'text' => "not a comment\n" },
          { 'text' => "\n", 'code' => 'extra' }
        )

        expect { described_class.from_hash(data) }.to raise_error(MultipleErrors) { |err|
          msgs = err.errors.map(&:message)
          expect(msgs).to include(
            match(/Invalid line in text block.*chart_of_accounts\.items\[0\]\.text/),
            match(/Text item at chart_of_accounts\.items\[1\] cannot include additional key "code"/)
          )
        }
      end

      it 'rejects non-round-trippable description lines and invalid receipts' do
        [
          '',
          "trailing\n",
          "bad\rline",
          "ok\n   \nok",
          '123 Main St',
          '# looks like a comment',
          'Receipt: 01/foo.pdf',
          '@title: Fake',
          'short_name: fake',
          "bad\0nul",
        ].each do |bad_desc|
          data = deep_copy(base_documents_hash)
          data['journals'][0]['items'][0]['description'] = bad_desc
          expect { described_class.from_hash(data) }
            .to raise_error(Error, /description/), "expected #{bad_desc.inspect} to be rejected"
        end

        empty_receipts = deep_copy(base_documents_hash)
        empty_receipts['journals'][0]['items'][0]['receipts'] = []
        expect { described_class.from_hash(empty_receipts) }
          .to raise_error(Error, /receipts.*non-empty array/)

        bad_receipt = deep_copy(base_documents_hash)
        bad_receipt['journals'][0]['items'][0]['receipts'] = ['  spaced.pdf  ']
        expect { described_class.from_hash(bad_receipt) }
          .to raise_error(Error, /Invalid receipt.*receipts\[0\]/)

        nul_json_desc = sample_book_set.to_json.sub('Office Supplies', 'Office\\u0000Supplies')
        expect { described_class.from_json(nul_json_desc) }
          .to raise_error(Error, /valid UTF-8 without NUL bytes/)

        nul_json_text = sample_book_set.to_json.sub('# Assets', '# \\u0000Assets')
        expect { described_class.from_json(nul_json_text) }
          .to raise_error(Error, /valid UTF-8 without NUL bytes/)
      end

      it 'reports AccountNotFoundError with DidYouMean suggestions, DateRangeError, and name conflicts' do
        data = deep_copy(base_documents_hash)
        data['journals'][0]['items'][0]['date'] = '2021-01-15'
        data['journals'][0]['items'][0]['lines'][0]['account_code'] = 'suppliez'
        data['journals'][1]['short_name'] = 'Index'
        data['journals'][1]['text_file_name'] = 'chart-of-accounts.txt'

        expect { described_class.from_hash(data, source: 'books.json') }
          .to raise_error(MultipleErrors) { |err|
            expect(err.errors.any?(AccountNotFoundError)).to be true
            expect(err.errors.any?(DateRangeError)).to be true
            msgs = err.errors.map(&:message)
            expect(msgs).to include(
              match(/2021-01-15 is not within.*journals\[0\]\.items\[0\]\.date in 'books\.json'/),
              match(/Account code 'suppliez'.*Did you mean 'supplies'\?/),
              match(/conflicts with a built-in report name/),
              match(/Duplicate document text_file_name 'chart-of-accounts\.txt'/)
            )
          }
      end

      it 'suppresses cascading account errors on rejected chart accounts and stops if chart is missing' do
        rejected_acct = deep_copy(base_documents_hash)
        rejected_acct['chart_of_accounts']['items'][0]['type'] = 'bogus'
        rejected_acct['journals'][0].delete('debit_or_credit')
        rejected_acct['journals'][0]['items'][0]['total'] = '99.00'
        expect { described_class.from_hash(rejected_acct) }.to raise_error(Error) do |err|
          expect(err.errors.size).to eq(1)
          expect(err.message).to include('Account type "bogus" is not valid')
        end

        invalid_code = deep_copy(base_documents_hash)
        invalid_code['chart_of_accounts']['items'][0]['code'] = 'ck!'
        invalid_code['journals'][0]['account_code'] = 'ck!'
        invalid_code['journals'][1]['items'][0]['lines'][0]['account_code'] = 'ck!'
        expect { described_class.from_hash(invalid_code) }.to raise_error(Error) do |err|
          expect(err.errors.size).to eq(1)
          expect(err.message).to include('Invalid account code "ck!"')
        end

        mixed_item = deep_copy(base_documents_hash)
        mixed_item['chart_of_accounts']['items'][0]['text'] = "\n"
        expect { described_class.from_hash(mixed_item) }.to raise_error(MultipleErrors) do |err|
          expect(err.errors.none?(AccountNotFoundError)).to be true
          expect(err.errors.map(&:message)).to include(match(/cannot include additional key "code"/))
        end

        missing_chart = deep_copy(base_documents_hash).tap { |h| h.delete('chart_of_accounts') }
        expect { described_class.from_hash(missing_chart) }
          .to raise_error(Error, /Missing required key 'chart_of_accounts'/)
      end
    end
  end
end
