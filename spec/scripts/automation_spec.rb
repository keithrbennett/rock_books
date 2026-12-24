# frozen_string_literal: true

require_relative '../spec_helper'
require 'fileutils'
require 'json'
require 'tmpdir'
require 'yaml'

require_relative '../../scripts/examples/automation/extract_payee_rules'
require_relative '../../scripts/examples/automation/csv_to_staging_json'
require_relative '../../scripts/examples/automation/render_journal'

RSpec.describe RockBooks::Automation do
  let(:tmp_dir) { Dir.mktmpdir('rock_books-automation-spec') }
  let(:chart_path) { File.join(tmp_dir, 'chart-of-accounts.txt') }
  let(:csv_path) { File.join(tmp_dir, '2026-visa.csv') }
  let(:prior_csv_path) { File.join(tmp_dir, '2025-visa.csv') }
  let(:prior_journal_path) { File.join(tmp_dir, '2025-visa.txt') }
  let(:rules_path) { File.join(tmp_dir, 'payee-rules.yaml') }
  let(:staging_path) { File.join(tmp_dir, 'staging.json') }
  let(:receipts_dir) { File.join(tmp_dir, 'receipts') }

  before do
    File.write(chart_path, <<~TXT)
      @doc_type: chart_of_accounts
      @title: Chart of Accounts - 2026
      @entity: Example LLC
      @start_date: 2026-01-01
      @end_date: 2026-12-31

      cc.visa    liability  Visa Credit Card
      ai.fees    expense    AI Fees
      inet.fees  expense    Internet & Hosting
      sw.exp     expense    Software Expense
      supplies   expense    Office Supplies
      meals.ent  expense    Meals & Entertainment
    TXT

    File.write(prior_csv_path, <<~CSV)
      Transaction Date,Post Date,Description,Category,Type,Amount,Memo
      12/15/2025,12/15/2025,AUTOMATIC PAYMENT - THANK,,Payment,100.00,
      11/10/2025,11/11/2025,HEROKU* OCT-108357374,Office & Shipping,Sale,-14.00,
      10/07/2025,10/08/2025,HEROKU* SEP-107813705,Office & Shipping,Sale,-14.00,
      09/06/2025,09/07/2025,DROPBOX FAX MONTHLY,Office & Shipping,Sale,-9.99,
      08/06/2025,08/06/2025,DROPBOX FAX MONTHLY,Office & Shipping,Sale,-9.99,
      07/07/2025,07/08/2025,AMAZON MKTPL*NL5WY4BI2,Merchandise & Inventory,Sale,-58.30,
      06/01/2025,06/02/2025,GOOGLE *GSUITE_acme,Office & Shipping,Sale,-7.20,
    CSV

    File.write(prior_journal_path, <<~TXT)
      @doc_type: journal
      @title: Visa Journal - 2025
      @short_name: visa
      @account_code: cc.visa
      @debit_or_credit: debit
      @date_prefix: 2025-

      06-01   7.20   sw.exp
      Google GSuite

      07-07  58.30   supplies
      Amazon USB adapter

      08-06   9.99   inet.fees
      Dropbox Fax

      09-06   9.99   sw.exp
      Dropbox Fax subscription

      10-07  14.00   inet.fees
      Heroku web hosting
      Receipt: multi/2025-heroku-web-hosting.pdf

      11-07  14.00   inet.fees
      Heroku web hosting
      Receipt: multi/2025-heroku-web-hosting.pdf
    TXT

    File.write(csv_path, <<~CSV)
      Transaction Date,Post Date,Description,Category,Type,Amount,Memo
      12/31/2025,01/02/2026,PRIOR YEAR ITEM,Office & Shipping,Sale,-5.00,
      12/26/2026,12/27/2026,HEROKU* DEC-200001,Office & Shipping,Sale,-14.00,
      12/15/2026,12/15/2026,AUTOMATIC PAYMENT - THANK,,Payment,50.00,
      11/07/2026,11/10/2026,BEER TALK CAFE &amp; BAR,Food & Drink,Sale,-28.43,
      07/06/2026,07/07/2026,AMAZON MKTPL*ABC123,Merchandise & Inventory,Return,12.50,
      01/01/2026,01/02/2026,GOOGLE *GSUITE_acme,Office & Shipping,Sale,-8.40,
    CSV

    File.write(rules_path, <<~YAML)
      ---
      exact:
        GOOGLE *GSUITE_acme: sw.exp
      patterns:
        - match: '\\AHEROKU\\*\\s+'
          account_code: inet.fees
          description: Heroku web hosting
          receipt: 'multi/%{year}-heroku-web-hosting.pdf'
      always_review:
        - '\\AAMAZON MKTPL'
    YAML

    FileUtils.mkdir_p(File.join(receipts_dir, 'multi'))
    FileUtils.mkdir_p(File.join(receipts_dir, '11'))
    File.write(File.join(receipts_dir, 'multi', '2026-heroku-web-hosting.pdf'), 'pdf')
    File.write(File.join(receipts_dir, '11', '2026-11-07-beer-talk-cafe.jpg'), 'jpg')
  end

  after do
    FileUtils.remove_entry(tmp_dir)
  end

  describe '.parse_rfc4180' do
    it 'parses quoted fields with embedded commas, escaped quotes, and CRLF line endings' do
      csv = "\uFEFFName,Notes\r\n\"ACME, \"\"North\"\"\",plain\r\n"
      expect(described_class.parse_rfc4180(csv)).to eq([
        %w[Name Notes],
        ['ACME, "North"', 'plain'],
      ])
    end

    it 'raises ArgumentError on unclosed quotes' do
      expect { described_class.parse_rfc4180("Name\n\"unclosed") }.to raise_error(ArgumentError)
    end
  end

  describe RockBooks::Automation::PayeeRulesExtractor do
    it 'extracts exact rules, dynamic patterns, always_review, conflicts, and unmatched rows' do
      extractor = described_class.new(
        csv_path:     prior_csv_path,
        journal_path: prior_journal_path
      )
      result = extractor.call
      rules = result['rules']

      expect(result['matched_count']).to eq(5)
      expect(result['unmatched_csv'].map { |r| r['date'] }).to eq(['2025-11-10'])
      expect(result['unmatched_journal'].map { |e| e['date'] }).to eq(['2025-11-07'])

      expect(rules['exact']['GOOGLE *GSUITE_acme']).to eq('sw.exp')
      expect(rules['patterns']).to eq([
        {
          'match'        => '\AHEROKU\*\s+',
          'account_code' => 'inet.fees',
          'receipt'      => 'multi/%{year}-heroku-web-hosting.pdf',
        },
      ])
      expect(rules['always_review']).to include('\AAMAZON MKTPL')
      expect(rules['conflicts']['DROPBOX FAX MONTHLY']).to eq(
        'account_codes' => {
          'inet.fees' => 1,
          'sw.exp'    => 1,
        }
      )

      yaml_text = extractor.to_yaml(rules)
      expect(YAML.safe_load(yaml_text)).to eq(rules)
    end
  end

  describe RockBooks::Automation::CsvToStagingJson do
    it 'extracts CSV deterministically, applies rules and receipts, and quarantines out-of-period rows' do
      payload = described_class.new(
        csv_path:     csv_path,
        account_code: 'cc.visa',
        short_name:   'visa',
        title:        'Visa Journal - 2026',
        chart_path:   chart_path,
        rules_path:   rules_path,
        receipts_dir: receipts_dir,
        closing_day:  21
      ).call

      meta = payload['metadata']
      expect(meta['total_csv_rows']).to eq(6)
      expect(meta['excluded_payment_count']).to eq(1)
      expect(meta['excluded_payment_sum']).to eq('50.00')
      expect(meta['out_of_period_count']).to eq(1)
      expect(meta['included_count']).to eq(4)
      expect(meta['included_amount_sum']).to eq('38.33')
      expect(meta['auto_matched_count']).to eq(2)
      expect(meta['needs_review_count']).to eq(2)

      expect(payload['out_of_period'].first['date']).to eq('2025-12-31')

      entries = payload['entries']
      expect(entries.map { |e| [e['date'], e['amount'], e['statement']] }).to eq([
        ['2026-01-01', '8.40', 'Jan. 21 statement'],
        ['2026-07-06', '-12.50', 'July 21 statement'],
        ['2026-11-07', '28.43', 'Nov. 21 statement'],
        ['2026-12-26', '14.00', '(2027) Jan. 21 statement'],
      ])

      gsuite = entries[0]
      expect(gsuite['account_code']).to eq('sw.exp')
      expect(gsuite['description']).to eq('GOOGLE *GSUITE_acme')
      expect(gsuite['needs_review']).to be(false)

      amazon = entries[1]
      expect(amazon['account_code']).to be_nil
      expect(amazon['needs_review']).to be(true)
      expect(amazon['review_note']).to include('always_review')

      beer = entries[2]
      expect(beer['clean_description']).to eq('BEER TALK CAFE & BAR')
      expect(beer['receipts']).to eq(['11/2026-11-07-beer-talk-cafe.jpg'])
      expect(beer['needs_review']).to be(true)

      heroku = entries[3]
      expect(heroku['account_code']).to eq('inet.fees')
      expect(heroku['receipts']).to eq(['multi/2026-heroku-web-hosting.pdf'])
      expect(heroku['needs_review']).to be(false)
    end

    it 'layers multiple --rules files so overrides can force always_review or change fields' do
      base_rules = File.join(tmp_dir, 'base-rules.yaml')
      override_rules = File.join(tmp_dir, 'override-rules.yaml')

      File.write(base_rules, <<~YAML)
        ---
        exact:
          GOOGLE *GSUITE_acme: sw.exp
          BEER TALK CAFE & BAR: meals.ent
        patterns:
          - match: '\\AHEROKU\\*\\s+'
            account_code: inet.fees
            receipt: 'multi/%{year}-heroku-web-hosting.pdf'
      YAML

      File.write(override_rules, <<~YAML)
        ---
        exact:
          GOOGLE *GSUITE_acme:
            description: Google GSuite
          BEER TALK CAFE & BAR:
            always_review: true
            review_note: Confirm meal vs personal
        patterns:
          - match: '\\AHEROKU\\*\\s+'
            account_code: sw.exp
            description: Heroku hosting
            review_description: true
            review_note: Note any add-on changes
      YAML

      payload = described_class.new(
        csv_path:     csv_path,
        account_code: 'cc.visa',
        short_name:   'visa',
        title:        'Visa Journal - 2026',
        chart_path:   chart_path,
        rules_paths:  [base_rules, override_rules],
        receipts_dir: receipts_dir,
        closing_day:  21
      ).call

      entries = payload['entries']
      gsuite = entries.find { |e| e['clean_description'] == 'GOOGLE *GSUITE_acme' }
      expect(gsuite['account_code']).to eq('sw.exp')
      expect(gsuite['description']).to eq('Google GSuite')
      expect(gsuite['needs_review']).to be(false)

      beer = entries.find { |e| e['clean_description'] == 'BEER TALK CAFE & BAR' }
      expect(beer['account_code']).to be_nil
      expect(beer['needs_review']).to be(true)
      expect(beer['review_note']).to eq('Confirm meal vs personal')

      heroku = entries.find { |e| e['clean_description'].start_with?('HEROKU*') }
      expect(heroku['account_code']).to eq('sw.exp')
      expect(heroku['description']).to eq('Heroku hosting')
      expect(heroku['needs_review']).to be(true)
      expect(heroku['review_note']).to eq('Note any add-on changes')
    end

    it 'supports review_description on exact overrides while keeping base account_code' do
      base_rules = File.join(tmp_dir, 'base-rules.yaml')
      override_rules = File.join(tmp_dir, 'override-rules.yaml')

      File.write(base_rules, <<~YAML)
        ---
        exact:
          GOOGLE *GSUITE_acme: sw.exp
      YAML

      File.write(override_rules, <<~YAML)
        ---
        exact:
          GOOGLE *GSUITE_acme:
            review_description: true
      YAML

      payload = described_class.new(
        csv_path:     csv_path,
        account_code: 'cc.visa',
        short_name:   'visa',
        title:        'Visa Journal - 2026',
        chart_path:   chart_path,
        rules_paths:  [base_rules, override_rules],
        closing_day:  21
      ).call

      gsuite = payload['entries'].find { |e| e['clean_description'] == 'GOOGLE *GSUITE_acme' }
      expect(gsuite['account_code']).to eq('sw.exp')
      expect(gsuite['description']).to eq('GOOGLE *GSUITE_acme')
      expect(gsuite['needs_review']).to be(true)
      expect(gsuite['review_note']).to include('Review description')
    end
  end

  describe RockBooks::Automation::JournalRenderer do
    let(:enriched_payload) do
      payload = RockBooks::Automation::CsvToStagingJson.new(
        csv_path:     csv_path,
        account_code: 'cc.visa',
        short_name:   'visa',
        title:        'Visa Journal - 2026',
        chart_path:   chart_path,
        rules_path:   rules_path,
        receipts_dir: receipts_dir,
        closing_day:  21
      ).call
      payload['entries'][1]['account_code'] = 'supplies'
      payload['entries'][1]['description'] = 'Amazon refund'
      payload['entries'][1]['needs_review'] = false
      payload['entries'][2]['account_code'] = 'meals.ent'
      payload['entries'][2]['description'] = 'Beer Talk Cafe & Bar'
      payload
    end

    it 'verifies against CSV and renders canonical full-date RockBooks text' do
      File.write(staging_path, JSON.pretty_generate(enriched_payload))
      result = described_class.new(
        staging_path: staging_path,
        csv_path:     csv_path,
        chart_path:   chart_path,
        receipts_dir: receipts_dir
      ).call

      text = result['text']
      expect(result['entry_count']).to eq(4)
      expect(result['amount_sum']).to eq('38.33')
      expect(result['todo_count']).to eq(1)
      expect(text).not_to include('@date_prefix:')
      expect(text).to include('2026-01-01  8.40  sw.exp')
      expect(text).to include('2026-07-06  -12.50  supplies')
      expect(text).to include('# TODO: Unmatched payee')
      expect(text).to include('# ---- (2027) Jan. 21 statement:')
      expect(text).to include('Receipt: multi/2026-heroku-web-hosting.pdf')
    end

    it 'fails in strict mode when any entry still has needs_review true' do
      File.write(staging_path, JSON.pretty_generate(enriched_payload))
      renderer = described_class.new(
        staging_path: staging_path,
        csv_path:     csv_path,
        chart_path:   chart_path,
        strict:       true
      )
      expect { renderer.call }.to raise_error(
        described_class::VerificationError, /still marked needs_review/
      )
    end

    it 'fails when an entry amount or description is tampered with or invalid' do
      enriched_payload['entries'][0]['amount'] = '9.40'
      enriched_payload['entries'][2]['description'] = '2 drinks at Beer Talk'
      enriched_payload['entries'][2]['account_code'] = 'cc.visa'
      File.write(staging_path, JSON.pretty_generate(enriched_payload))

      renderer = described_class.new(
        staging_path: staging_path,
        csv_path:     csv_path,
        chart_path:   chart_path
      )
      expect { renderer.call }.to raise_error(described_class::VerificationError) do |error|
        expect(error.message).to include('Transaction (date, amount) mismatch vs CSV')
        expect(error.message).to include('Amount sum mismatch')
        expect(error.message).to include("matches the journal's own account_code")
        expect(error.message).to include('cannot start with a digit')
      end
    end
  end
end
