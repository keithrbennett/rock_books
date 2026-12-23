# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'ostruct'
require 'yaml'
require_relative '../../../../lib/rock_books'

module RockBooks
  RSpec.describe Serialization::ResultsSerializer do
    let(:sample_input_dir) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
    end
    let(:sample_receipt_dir) do
      File.expand_path('../../../../sample_data/minimal/receipts', __dir__)
    end
    let(:sample_book_set) { BookSetLoader.load(sample_input_dir) }
    let(:fixed_time) { Time.new(2018, 2, 1, 7, 30, 0, '-05:00') }
    let(:fixed_context) do
      ReportContext.new(sample_book_set, report_time: fixed_time, version: '0.14.0')
    end
    let(:sample_receipts_data) do
      ReceiptsReportData.new(
        all_entries: sample_book_set.all_entries,
        receipt_dir: sample_receipt_dir
      ).fetch
    end

    describe 'canonical results JSON and YAML on sample_data/minimal' do
      it 'serializes exact key order, values, sign conventions, and receipts without mutating report_time' do
        original_utc_offset = fixed_time.utc_offset
        json = described_class.to_json(
          sample_book_set, context: fixed_context, receipts_data: sample_receipts_data
        )
        yaml = described_class.to_yaml(
          sample_book_set, context: fixed_context, receipts_data: sample_receipts_data
        )

        # Must use getutc (not mutating utc) so shared ReportContext#report_time keeps its offset.
        expect(fixed_time.utc_offset).to eq(original_utc_offset)
        expect(json).to end_with("\n")
        expect(json).not_to end_with("\n\n")
        expect(yaml).not_to include('!ruby/')
        expect(yaml).not_to match(/[&*]\d+/)

        parsed = JSON.parse(json)
        expect(YAML.safe_load(yaml)).to eq(parsed)

        # Top-level structure: flat data-shape inputs + results.
        expect(parsed.keys).to eq(%w[rockbooks_format_version content chart_of_accounts journals results])
        expect(parsed['rockbooks_format_version']).to eq(FORMAT_VERSION)
        expect(parsed['content']).to eq('results')
        expect(parsed['chart_of_accounts']).to eq(
          Serialization::Serializer.chart_of_accounts_to_h(sample_book_set.chart_of_accounts, content: 'data')
        )
        expect(parsed['journals']).to eq(
          sample_book_set.journals.map { |j| Serialization::Serializer.journal_to_h(j, content: 'data') }
        )

        results = parsed['results']
        expect(results.keys).to eq(%w[
          generated_at rockbooks_version expanded_entries account_totals
          journal_totals income_statement balance_sheet receipts
        ])
        expect(results['generated_at']).to eq('2018-02-01T12:30:00Z')
        expect(results['rockbooks_version']).to eq('0.14.0')

        # expanded_entries: journal order, account_code key, no total_absolute_value.
        expanded = results['expanded_entries']
        expect(expanded.size).to eq(sample_book_set.all_entries.size)
        expect(expanded.map { |e| [e['journal_short_name'], e['entry_index']] }).to eq([
          ['ck.hsbc.disb', 0], ['ck.hsbc.disb', 1], ['ck.hsbc.disb', 2],
          ['general', 0], ['general', 1], ['general', 2],
          ['hsbc_visa', 0], ['hsbc_visa', 1], ['hsbc_visa', 2],
          ['hsbc_visa', 3], ['hsbc_visa', 4], ['hsbc_visa', 5]
        ])
        first_entry = expanded.first
        expect(first_entry.keys).to eq(%w[journal_short_name entry_index date acct_amounts])
        expect(first_entry['acct_amounts']).to eq([
          { 'account_code' => 'ck.hsbc', 'amount' => '5000.00' },
          { 'account_code' => 'own.equity', 'amount' => '-5000.00' },
        ])

        # account_totals: raw debit/credit signs in chart order.
        acct_totals = results['account_totals']
        expect(acct_totals.keys).to eq(%w[by_account grand_total])
        expect(acct_totals['grand_total']).to eq('0.00')
        expect(acct_totals['by_account'].keys).to eq(%w[
          ck.hsbc cc.hsbc.visa loan.to.sh own.equity sls.cons
          conf.fees cowork.fees insurance supplies
          tr.airfare tr.lodging tr.mileage tr.perdiem.mi
        ])
        expect(acct_totals['by_account']['sls.cons']).to eq('-10000.00')

        # journal_totals: book_set.journals order, each by_account in chart order.
        expect(results['journal_totals'].keys).to eq(%w[ck.hsbc.disb general hsbc_visa])
        expect(results['journal_totals']['ck.hsbc.disb']).to eq(
          'by_account'  => {
            'ck.hsbc'      => '13000.00',
            'cc.hsbc.visa' => '2000.00',
            'own.equity'   => '-5000.00',
            'sls.cons'     => '-10000.00',
          },
          'grand_total' => '0.00'
        )

        # income_statement: sign-reversed income, positive expenses.
        inc_stat = results['income_statement']
        expect(inc_stat.keys).to eq(%w[start_date end_date income expense net_income])
        expect(inc_stat['income']).to eq('by_account' => { 'sls.cons' => '10000.00' }, 'total' => '10000.00')
        expect(inc_stat['expense']['total']).to eq('3019.95')
        expect(inc_stat['net_income']).to eq('6980.05')

        # balance_sheet: current_period_retained_earnings precedes total in equity.
        bal_sheet = results['balance_sheet']
        expect(bal_sheet.keys).to eq(%w[end_date asset liability equity grand_total])
        expect(bal_sheet['asset']).to eq('by_account' => { 'ck.hsbc' => '13000.00' }, 'total' => '13000.00')
        expect(bal_sheet['liability']['total']).to eq('1019.95')
        expect(bal_sheet['equity'].keys).to eq(%w[by_account current_period_retained_earnings total])
        expect(bal_sheet['equity']['current_period_retained_earnings']).to eq('6980.05')
        expect(bal_sheet['equity']['total']).to eq('11980.05')
        expect(bal_sheet['grand_total']).to eq('0.00')

        # receipts: fixed key order missing, existing, unused.
        receipts = results['receipts']
        expect(receipts.keys).to eq(%w[missing existing unused])
        expect(receipts['existing']).to eq([
          { 'receipt' => '01/2018-01-01-sample-receipt.jpg', 'journal' => 'hsbc_visa' },
        ])
        expect(receipts['missing'].size).to eq(5)
        expect(receipts['unused']).to eq([])

        # DataLoader continues rejecting content: 'results'.
        expect { Serialization::DataLoader.from_json(json) }
          .to raise_error(Error, /Unsupported content 'results'/)
      end

      it 'omits results.receipts when receipts_data is nil and supports from_run' do
        json_no_receipts = described_class.to_json(sample_book_set, context: fixed_context)
        parsed = JSON.parse(json_no_receipts)
        expect(parsed['results']).not_to have_key('receipts')

        # Default context works without explicit context: or bs_is_data:.
        default_hash = described_class.to_h(sample_book_set)
        expect(default_hash['results']['rockbooks_version']).to eq(VERSION)
        expect(default_hash['results']).not_to have_key('receipts')

        opts_with_receipts = OpenStruct.new(
          input_dir:   sample_input_dir,
          output_dir:  '/tmp',
          receipt_dir: sample_receipt_dir,
          do_receipts: true
        )
        run = ReportRun.new(
          book_set:    sample_book_set,
          run_options: opts_with_receipts,
          context:     fixed_context,
          output_dir:  '/tmp',
          formats:     []
        )
        expect(described_class.run_to_json(run)).to eq(
          described_class.to_json(
            sample_book_set, context: fixed_context, receipts_data: sample_receipts_data
          )
        )
        expect(described_class.run_to_yaml(run)).to eq(
          described_class.to_yaml(
            sample_book_set, context: fixed_context, receipts_data: sample_receipts_data
          )
        )

        opts_without_receipts = OpenStruct.new(
          input_dir:   sample_input_dir,
          output_dir:  '/tmp',
          do_receipts: false
        )
        run_no_receipts = ReportRun.new(
          book_set:    sample_book_set,
          run_options: opts_without_receipts,
          context:     fixed_context,
          output_dir:  '/tmp',
          formats:     []
        )
        expect(described_class.from_run(run_no_receipts)['results']).not_to have_key('receipts')
      end
    end

    describe 'ordering, zero-entry journals, empty sections, zero-net accounts, and duplicate postings' do
      it 'orders by_account in chart order even when posting order and date order differ' do
        chart = ChartOfAccounts.new(
          title:      'Order Chart',
          entity:     'Test Co',
          start_date: Date.iso8601('2020-01-01'),
          end_date:   Date.iso8601('2020-12-31'),
          items:      [
            Account.new('z.asset', :asset, 'Z Asset'),
            Account.new('a.asset', :asset, 'A Asset'),
            Account.new('m.exp', :expense, 'M Expense'),
            Account.new('b.exp', :expense, 'B Expense'),
          ]
        )
        # Post b.exp first on a later date, then m.exp and duplicate postings + zero-net pair.
        j1 = Journal.new(
          doc_type:        'journal',
          title:           'Checking',
          short_name:      'ck',
          account_code:    'z.asset',
          debit_or_credit: :debit,
          items:           [
            JournalEntry.new(
              date:  Date.iso8601('2020-03-01'),
              total: '30.00',
              lines: [
                EntryLine.new('b.exp', '10.00'),
                EntryLine.new('b.exp', '20.00'),
              ]
            ),
            JournalEntry.new(
              date:  Date.iso8601('2020-01-15'),
              total: '10.00',
              lines: [EntryLine.new('m.exp', '10.00')]
            ),
            JournalEntry.new(
              date:  Date.iso8601('2020-02-01'),
              total: '-10.00',
              lines: [EntryLine.new('m.exp', '-10.00')]
            ),
          ]
        )
        empty_j = Journal.new(
          doc_type:   'general_journal',
          title:      'Empty General',
          short_name: 'empty_gen',
          items:      []
        )
        bs = BookSet.new(chart_of_accounts: chart, journals: [j1, empty_j])
        ctx = ReportContext.new(bs, report_time: fixed_time, version: '0.14.0')

        result = described_class.to_h(bs, context: ctx)['results']

        # Duplicate postings in entry 0 are preserved verbatim (not merged).
        expect(result['expanded_entries'][0]['acct_amounts']).to eq([
          { 'account_code' => 'z.asset', 'amount' => '-30.00' },
          { 'account_code' => 'b.exp', 'amount' => '10.00' },
          { 'account_code' => 'b.exp', 'amount' => '20.00' },
        ])

        # Chart order: z.asset, m.exp (netted to 0.00!), b.exp (even though b.exp was posted first).
        expect(result['account_totals']['by_account'].keys).to eq(%w[z.asset m.exp b.exp])
        expect(result['account_totals']['by_account']['m.exp']).to eq('0.00')
        expect(result['journal_totals']['ck']['by_account'].keys).to eq(%w[z.asset m.exp b.exp])
        expect(result['journal_totals']['empty_gen']).to eq('by_account' => {}, 'grand_total' => '0.00')

        # Empty income, liability, and equity sections emit {} and "0.00".
        expect(result['income_statement']['income']).to eq('by_account' => {}, 'total' => '0.00')
        expect(result['income_statement']['expense']['by_account'].keys).to eq(%w[m.exp b.exp])
        expect(result['balance_sheet']['liability']).to eq('by_account' => {}, 'total' => '0.00')
        expect(result['balance_sheet']['equity']).to eq(
          'by_account'                       => {},
          'current_period_retained_earnings' => '-30.00',
          'total'                            => '-30.00'
        )
        expect(result['balance_sheet']['grand_total']).to eq('0.00')
      end
    end

    describe 'validation and error handling' do
      it 'validates book_set upfront and rejects mismatched context, bad receipts_data, or old json' do
        expect { described_class.to_h('not a book set') }.to raise_error(Error, /Expected BookSet/)

        bad_j = Journal.new(
          doc_type: 'journal', title: 'Bad', short_name: 'bad',
          account_code: 'nosuch', debit_or_credit: :debit, items: []
        )
        bad_bs = BookSet.new(chart_of_accounts: sample_book_set.chart_of_accounts, journals: [bad_j])
        expect { described_class.to_h(bad_bs) }.to raise_error(AccountNotFoundError)

        other_bs = BookSet.new(
          chart_of_accounts: sample_book_set.chart_of_accounts,
          journals:          [sample_book_set.journals.first]
        )
        expect { described_class.to_h(other_bs, context: fixed_context) }
          .to raise_error(Error, /ReportContext does not belong/)
        expect { described_class.to_h(other_bs, bs_is_data: BsIsData.new(fixed_context)) }
          .to raise_error(Error, /BsIsData does not belong/)
        expect { described_class.to_h(sample_book_set, bs_is_data: 'not bs_is') }
          .to raise_error(Error, /Expected BsIsData/)
        expect { described_class.from_run(nil) }.to raise_error(Error, /Expected ReportRun/)

        expect { described_class.to_h(sample_book_set, receipts_data: { missing: [] }) }
          .to raise_error(Error, /receipts_data must be a Hash/)
        expect do
          described_class.to_h(
            sample_book_set,
            receipts_data: { missing: [{ 'receipt' => 'a.pdf', 'journal' => 'j' }], existing: [], unused: [] }
          )
        end.to raise_error(Error, /Invalid receipt entry/)
        expect do
          described_class.to_h(
            sample_book_set,
            receipts_data: { missing: ['bad'], existing: [], unused: [] }
          )
        end.to raise_error(Error, /Invalid receipt entry/)
        expect do
          described_class.to_h(
            sample_book_set,
            receipts_data: { missing: [], existing: [], unused: [nil] }
          )
        end.to raise_error(Error, /Invalid unused receipt path/)

        stub_const('JSON::VERSION', '2.7.2')
        expect { described_class.to_json(sample_book_set, context: fixed_context) }
          .to raise_error(Error, /requires json >= 2\.8/)
      end
    end
  end
end
