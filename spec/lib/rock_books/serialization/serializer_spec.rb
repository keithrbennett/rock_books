# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'yaml'
require_relative '../../../../lib/rock_books'

module RockBooks
  RSpec.describe Serialization::Serializer do
    let(:sample_input_dir) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
    end
    let(:sample_book_set) { BookSetLoader.load(sample_input_dir) }

    def build_book_set(include_empty_journal: false)
      chart = ChartOfAccounts.new(
        doc_type:       'chart_of_accounts',
        text_file_name: 'chart.txt',
        title:          'Test Chart',
        entity:         'Test Entity',
        start_date:     Date.iso8601('2020-01-01'),
        end_date:       Date.iso8601('2020-12-31'),
        items:          [
          TextBlock.new(text: "\n# Assets\n\n"),
          Account.new(code: 'ck', type: :asset, name: 'Checking'),
          Account.new(code: 'supplies', type: :expense, name: 'Supplies'),
          Account.new(code: 'equity', type: :equity, name: 'Equity'),
        ]
      )
      regular = Journal.new(
        doc_type:        'journal',
        text_file_name:  'checking.txt',
        title:           'Checking Journal',
        short_name:      'ck',
        account_code:    'ck',
        debit_or_credit: :debit,
        items:           [
          TextBlock.new(text: "\n"),
          JournalEntry.new(
            date:        Date.iso8601('2020-02-01'),
            total:       '25.50',
            lines:       [EntryLine.new(account_code: 'supplies', amount: '25.50')],
            description: 'Paper',
            receipts:    ['02/paper.pdf']
          ),
          JournalEntry.new(
            date:  Date.iso8601('2020-02-02'),
            total: '10.00',
            lines: [
              EntryLine.new(account_code: 'supplies', amount: '6.00'),
              EntryLine.new(account_code: 'equity', amount: '4.00'),
            ]
          ),
        ]
      )
      general = Journal.new(
        doc_type:       'general_journal',
        text_file_name: 'general.txt',
        title:          'General Journal',
        short_name:     'gen',
        items:          [
          JournalEntry.new(
            date:  Date.iso8601('2020-02-03'),
            lines: [
              EntryLine.new(account_code: 'ck', amount: '100.00'),
              EntryLine.new(account_code: 'equity', amount: '-100.00'),
            ]
          ),
        ]
      )
      journals = [regular, general]
      if include_empty_journal
        journals << Journal.new(
          doc_type:        'journal',
          title:           'Empty Journal',
          short_name:      'empty',
          account_code:    'ck',
          debit_or_credit: :credit,
          items:           []
        )
      end
      BookSet.new(chart_of_accounts: chart, journals: journals)
    end

    describe 'canonical documents JSON and YAML on sample_data/minimal' do
      it 'serializes with exact key order, formatting, trailing newline, and lossless items' do
        json = sample_book_set.to_json
        expect(json).to eq(described_class.to_json(sample_book_set))
        expect(json).to end_with("\n")
        expect(json).not_to end_with("\n\n")
        expect(json).to start_with("{\n  \"rockbooks_format_version\": 1,\n  \"content\": \"documents\",\n")

        parsed = JSON.parse(json)
        expect(parsed.keys).to eq(%w[rockbooks_format_version content chart_of_accounts journals])
        expect(parsed['rockbooks_format_version']).to eq(FORMAT_VERSION)
        expect(parsed['content']).to eq('documents')

        chart = parsed['chart_of_accounts']
        expect(chart.keys).to eq(%w[doc_type text_file_name title entity start_date end_date items])
        expect(chart['text_file_name']).to eq('2018-xyz-chart-of-accounts.txt')
        expect(chart['items'].first).to eq('text' => "\n\n# Assets\n\n")
        expect(chart['items'][1]).to eq('code' => 'ck.hsbc', 'type' => 'asset', 'name' => 'HSBC Checking')
        expect(chart['items'][1].keys).to eq(%w[code type name])

        journals = parsed['journals']
        expect(journals.map { |j| j['short_name'] }).to eq(%w[ck.hsbc.disb general hsbc_visa])

        checking, general, visa = journals
        expect(checking.keys).to eq(
          %w[doc_type text_file_name title short_name account_code debit_or_credit items]
        )
        expect(checking['items'][1]).to eq(
          'date'        => '2018-01-01',
          'total'       => '-5000.00',
          'lines'       => [{ 'account_code' => 'own.equity', 'amount' => '-5000.00' }],
          'description' => 'Initial Deposit from Shareholder'
        )
        # Entry with no description or receipts omits both optional keys.
        expect(checking['items'][3].keys).to eq(%w[date total lines])

        # General journal omits account_code and debit_or_credit; its entries omit total.
        expect(general.keys).to eq(%w[doc_type text_file_name title short_name items])
        expect(general['items'][1].keys).to eq(%w[date lines description])
        expect(general['items'][1]['lines']).to eq([
          { 'account_code' => 'tr.airfare', 'amount' => '300.00' },
          { 'account_code' => 'loan.to.sh', 'amount' => '-300.00' },
        ])

        # Visa journal keeps explicit debit_or_credit and separate receipts list.
        expect(visa['debit_or_credit']).to eq('debit')
        expect(visa['items'][1].keys).to eq(%w[date total lines description receipts])
        expect(visa['items'][1]['description']).to eq('Office Supplies')
        expect(visa['items'][1]['receipts']).to eq(['01/2018-01-01-sample-receipt.jpg'])
        expect(visa['items'].last).to eq('text' => "\n\n")
      end

      it 'serializes YAML with zero Ruby tags or aliases that loads cleanly via bare YAML.safe_load' do
        yaml = sample_book_set.to_yaml
        expect(yaml).to eq(described_class.to_yaml(sample_book_set))
        expect(yaml).to start_with("---\nrockbooks_format_version: 1\ncontent: documents\n")
        expect(yaml).not_to include('!ruby/')
        expect(yaml).not_to match(/[&*]\d+/)

        loaded = YAML.safe_load(yaml)
        expect(loaded).to eq(JSON.parse(sample_book_set.to_json))
        expect(loaded['chart_of_accounts']['start_date']).to be_a(String)
        expect(loaded['journals'].first['items'][1]['total']).to be_a(String)
      end

      it 'serializes a single journal to clean safe YAML matching the canonical schema' do
        visa = sample_book_set.journals.find { |j| j.short_name == 'hsbc_visa' }
        visa_yaml = YAML.dump(described_class.journal_to_h(visa), line_width: -1)

        expect(visa_yaml).not_to include('!ruby/')
        expect(YAML.safe_load(visa_yaml)).to eq(described_class.journal_to_h(visa))
        expect(visa_yaml).to include("date: '2018-01-01'\n  total: '257.25'\n")
        expect(visa_yaml).to include("receipts:\n  - 01/2018-01-01-sample-receipt.jpg\n")
      end
    end

    describe "content: 'data' mode" do
      it 'omits text_file_name and TextBlocks, using accounts and entries keys' do
        json = sample_book_set.to_json(content: 'data')
        parsed = JSON.parse(json)

        expect(parsed['rockbooks_format_version']).to eq(1)
        expect(parsed['content']).to eq('data')

        chart = parsed['chart_of_accounts']
        expect(chart.keys).to eq(%w[doc_type title entity start_date end_date accounts])
        expect(chart).not_to have_key('text_file_name')
        expect(chart).not_to have_key('items')
        expect(chart['accounts'].size).to eq(sample_book_set.chart_of_accounts.accounts.size)
        expect(chart['accounts'].none? { |a| a.key?('text') }).to be true

        checking, general, visa = parsed['journals']
        expect(checking.keys).to eq(%w[doc_type title short_name account_code debit_or_credit entries])
        expect(general.keys).to eq(%w[doc_type title short_name entries])
        expect(visa['entries'].size).to eq(6)
        expect(visa['entries'].none? { |e| e.key?('text') }).to be true

        yaml = sample_book_set.to_yaml(content: 'data')
        expect(yaml).not_to include('!ruby/')
        expect(YAML.safe_load(yaml)).to eq(parsed)
      end
    end

    describe 'canonical formatting guarantees' do
      it 'formats empty arrays inline as [] in JSON' do
        bs = build_book_set(include_empty_journal: true)
        expect(bs.to_json).to include("\"items\": []\n")
        expect(bs.to_json(content: 'data')).to include("\"entries\": []\n")

        empty_bs = BookSet.new(chart_of_accounts: bs.chart_of_accounts, journals: [])
        expect(empty_bs.to_json).to include("\"journals\": []\n")
      end

      it 'produces byte-for-byte identical JSON and YAML for two separately constructed equal models' do
        bs1 = build_book_set(include_empty_journal: true)
        bs2 = build_book_set(include_empty_journal: true)

        expect(bs1).to eq(bs2)
        expect(bs1).not_to equal(bs2)
        expect(bs1.to_json).to eq(bs2.to_json)
        expect(bs1.to_yaml).to eq(bs2.to_yaml)
        expect(bs1.to_json(content: 'data')).to eq(bs2.to_json(content: 'data'))
        expect(bs1.to_yaml(content: 'data')).to eq(bs2.to_yaml(content: 'data'))
      end

      it 'returns fresh mutable Hashes and Strings from to_h without leaking internal references' do
        bs = build_book_set
        hash = bs.to_h
        hash['chart_of_accounts']['title'] << ' mutated'
        hash['journals'][0]['items'][1]['receipts'][0] << '.mutated'

        expect(bs.chart_of_accounts.title).to eq('Test Chart')
        expect(bs.journals[0].entries[0].receipts).to eq(['02/paper.pdf'])
      end

      it 'supports JSON.generate, JSON.pretty_generate, embedded to_json, and YAML.dump without Ruby tags' do
        bs = build_book_set(include_empty_journal: true)

        expect(JSON.parse(JSON.generate(bs))).to eq(bs.to_h)
        expect("#{JSON.pretty_generate(bs)}\n").to eq(bs.to_json)
        expect(JSON.parse({ 'book' => bs }.to_json)).to eq('book' => bs.to_h)

        dumped_yaml = YAML.dump(bs)
        expect(dumped_yaml).not_to include('!ruby/')
        expect(YAML.safe_load(dumped_yaml)).to eq(bs.to_h)

        expect(bs.to_yaml({})).to eq(bs.to_yaml)
        expect(bs.to_yaml(nil)).to eq(bs.to_yaml)
        expect(YAML.safe_load(bs.to_yaml(line_width: 80))).to eq(bs.to_h)
        expect(YAML.safe_load(bs.to_yaml(content: 'data', line_width: 80)))
          .to eq(bs.to_h(content: 'data'))
      end
    end

    describe 'validation and legacy method removal' do
      it 'rejects unsupported content kinds and wrong argument types' do
        bs = build_book_set
        expect { bs.to_h(content: 'results') }.to raise_error(Error, /Invalid content kind "results"/)
        expect { bs.to_json(content: :documents) }.to raise_error(Error, /Invalid content kind :documents/)
        expect { described_class.to_h('not a book set') }.to raise_error(Error, /Expected BookSet/)
        expect { described_class.chart_of_accounts_to_h('x') }
          .to raise_error(Error, /Expected ChartOfAccounts/)
        expect { described_class.journal_to_h('x') }.to raise_error(Error, /Expected Journal/)

        stub_const('JSON::VERSION', '2.7.2')
        expect { bs.to_json }.to raise_error(Error, /requires json >= 2\.8 \(loaded 2\.7\.2\)/)
        expect { JSON.pretty_generate(bs) }.to raise_error(Error, /requires json >= 2\.8/)
      end

      it 'removes legacy to_json / to_yaml / to_h methods from Journal, JournalEntry, and AcctAmount' do
        expect(Journal.instance_methods(false)).not_to include(:to_h, :to_json, :to_yaml)
        expect(JournalEntry.instance_methods(false)).not_to include(:to_json)
        expect(AcctAmount.instance_methods(false)).not_to include(:to_json)
      end
    end
  end
end
