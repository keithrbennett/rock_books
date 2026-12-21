# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'stringio'
require 'tmpdir'
require_relative '../../../../lib/rock_books'

module RockBooks
  RSpec.describe Text::Writer do
    let(:sample_input_dir) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
    end
    let(:sample_receipt_dir) do
      File.expand_path('../../../../sample_data/minimal/receipts', __dir__)
    end
    let(:sample_book_set) { BookSetLoader.load(sample_input_dir) }

    describe 'round-trips on sample_data/minimal and spec/samples' do
      it 'round-trips sample_data/minimal through Writer and BookSetLoader with identical models and JSON' do
        Dir.mktmpdir do |tmp_dir|
          written = described_class.write_book_set(sample_book_set, tmp_dir)
          expect(written.map { |p| File.basename(p) }).to eq(%w[
            2018-xyz-chart-of-accounts.txt
            2018-xyz-checking-journal.txt
            2018-xyz-general-journal.txt
            2018-xyz-visa-journal.txt
          ])

          # Regenerated text writes full YYYY-MM-DD dates, lowercase account types, and no @date_prefix:.
          chart_txt = File.read(written.first)
          expect(chart_txt).to include('ck.hsbc        asset      HSBC Checking')
          expect(chart_txt).to include('own.equity     equity     Owner\'s Equity')

          visa_txt = File.read(written.last)
          expect(visa_txt).not_to include('@date_prefix:')
          expect(visa_txt).to include("2018-01-01  257.25  supplies\n")
          expect(visa_txt).to include("Office Supplies\nReceipt: 01/2018-01-01-sample-receipt.jpg\n")

          reloaded = BookSetLoader.load(tmp_dir)
          expect(reloaded).to eq(sample_book_set)
          expect(reloaded.to_json).to eq(sample_book_set.to_json)
          expect(reloaded.to_yaml).to eq(sample_book_set.to_yaml)
        end
      end

      it 'round-trips spec/samples/chart_of_accounts.txt and spec/samples/general_journal.txt' do
        samples_dir = File.expand_path('../../../samples', __dir__)
        chart = ChartOfAccounts.from_file(File.join(samples_dir, 'chart_of_accounts.txt'))
        written_chart = described_class.format_chart_of_accounts(chart)
        reparsed_chart = Text::ChartOfAccountsParser.parse_string(
          written_chart, filespec: chart.text_file_name
        )
        expect(reparsed_chart).to eq(chart)

        numeric_chart = ChartOfAccounts.new(
          title:      'Numeric',
          entity:     'Example, Inc.',
          start_date: Date.iso8601('2018-01-01'),
          end_date:   Date.iso8601('2018-12-31'),
          items:      [
            Account.new('101', :asset, 'Cash'),
            Account.new('141', :asset, 'AR'),
            Account.new('142', :asset, 'Allowance'),
            Account.new('201', :liability, 'AP'),
            Account.new('301', :equity, 'Equity'),
          ]
        )
        gen = Journal.from_file(numeric_chart, File.join(samples_dir, 'general_journal.txt'))
        written_gen = described_class.format_journal(gen)
        expect(written_gen).not_to include('@date_prefix:')
        expect(written_gen).to include('2018-01-01  101  1000.00  141  2500.00')
        reparsed_gen = Text::JournalParser.parse_string(
          numeric_chart, written_gen, filespec: gen.text_file_name
        )
        expect(reparsed_gen).to eq(gen)
      end
    end

    describe 'formatting edge cases and default_spacing' do
      it 'handles splits, equity, multi-line descriptions, receipts, comments, and default filenames' do
        chart = ChartOfAccounts.new(
          title:      '2020 Chart',
          entity:     'Acme LLC',
          start_date: Date.iso8601('2020-01-01'),
          end_date:   Date.iso8601('2020-12-31'),
          items:      [
            TextBlock.new(text: "\n# Accounts\n"),
            Account.new('ck', :asset, 'Checking'),
            Account.new('eq', :equity, 'Owner Equity'),
            Account.new('sup', :expense, 'Supplies'),
            Account.new('ship', :expense, 'Shipping'),
          ]
        )
        journal = Journal.new(
          doc_type:        'journal',
          title:           'Checking',
          short_name:      'ck',
          account_code:    'ck',
          debit_or_credit: :debit,
          items:           [
            TextBlock.new(text: "\n# January\n\n"),
            JournalEntry.new(
              date:        Date.iso8601('2020-01-10'),
              total:       '50.00',
              lines:       [
                EntryLine.new('sup', '30.00'),
                EntryLine.new('ship', '20.00'),
              ],
              description: "First line\nSecond line",
              receipts:    ['01/r1.pdf', '01/r2.jpg']
            ),
            TextBlock.new(text: "\n"),
            JournalEntry.new(
              date:  Date.iso8601('2020-01-15'),
              total: '-100.00',
              lines: [EntryLine.new('eq', '-100.00')]
            ),
          ]
        )
        bs = BookSet.new(chart_of_accounts: chart, journals: [journal])

        journal_txt = described_class.format_journal(journal)
        expect(journal_txt).to include("2020-01-10  50.00  sup  30.00  ship  20.00\n")
        expect(journal_txt).to include("First line\nSecond line\nReceipt: 01/r1.pdf\nReceipt: 01/r2.jpg\n")
        # Single-line regular entry uses one-account short form.
        expect(journal_txt).to include("2020-01-15  -100.00  eq\n")

        Dir.mktmpdir do |tmp_dir|
          written = described_class.write_book_set(bs, tmp_dir)
          expect(written.map { |p| File.basename(p) }).to eq(%w[chart-of-accounts.txt ck.txt])
          reloaded = BookSetLoader.load(tmp_dir)
          expect(reloaded).to eq(bs)
          expect(reloaded.to_json).to eq(bs.to_json)
        end
      end

      it 'supports both exact round-trip and readable default_spacing for data-loaded BookSets' do
        data_bs = Serialization::DataLoader.from_json(sample_book_set.to_json(content: 'data'))

        Dir.mktmpdir do |exact_dir|
          described_class.write_book_set(data_bs, exact_dir)
          reloaded_exact = BookSetLoader.load(exact_dir)
          expect(reloaded_exact).to eq(data_bs)
          expect(reloaded_exact.to_json).to eq(data_bs.to_json)
        end

        Dir.mktmpdir do |spaced_dir|
          written = described_class.write_book_set(data_bs, spaced_dir, default_spacing: true)
          chart_txt = File.read(written.first)
          expect(chart_txt).to include("\n\n# Assets\n\n")
          expect(chart_txt).to include("\n\n# Liabilities\n\n")
          expect(chart_txt).to include("\n\n# Equity\n\n")
          expect(chart_txt).to include("\n\n# Income\n\n")
          expect(chart_txt).to include("\n\n# Expenses\n\n")

          reloaded_spaced = BookSetLoader.load(spaced_dir)
          expect(reloaded_spaced.to_json(content: 'data')).to eq(data_bs.to_json(content: 'data'))
          expect(reloaded_spaced.all_entries).to eq(sample_book_set.all_entries)
        end
      end
    end

    describe 'validation and error handling' do
      it 'validates BookSet invariants (filenames, short_names, accounts, dates, non-empty) before writing' do
        data = sample_book_set.to_h(content: 'data')
        data['journals'][0]['short_name'] = 'chart-of-accounts'
        colliding_bs = Serialization::DataLoader.from_hash(data)

        Dir.mktmpdir do |tmp_dir|
          target_dir = File.join(tmp_dir, 'out')
          expect { described_class.write_book_set(colliding_bs, target_dir) }
            .to raise_error(Error, /Duplicate document text_file_name 'chart-of-accounts\.txt'/)
          expect(Dir.exist?(target_dir)).to be false

          empty_bs = BookSet.new(chart_of_accounts: sample_book_set.chart_of_accounts, journals: [])
          expect { described_class.write_book_set(empty_bs, target_dir) }
            .to raise_error(Error, /Cannot write a BookSet with no journals/)
          expect(Dir.exist?(target_dir)).to be false

          reserved_j = Journal.new(
            doc_type: 'journal', title: 'R', short_name: 'index',
            account_code: 'ck.hsbc', debit_or_credit: :debit, items: []
          )
          reserved_bs = BookSet.new(
            chart_of_accounts: sample_book_set.chart_of_accounts, journals: [reserved_j]
          )
          expect { described_class.write_book_set(reserved_bs, target_dir) }
            .to raise_error(Error, /conflicts with a built-in report name/)
          expect(Dir.exist?(target_dir)).to be false

          bad_acct_j = Journal.new(
            doc_type: 'journal', title: 'Bad', short_name: 'bad',
            account_code: 'nosuch', debit_or_credit: :debit, items: []
          )
          bad_acct_bs = BookSet.new(
            chart_of_accounts: sample_book_set.chart_of_accounts, journals: [bad_acct_j]
          )
          expect { described_class.write_book_set(bad_acct_bs, target_dir) }
            .to raise_error(AccountNotFoundError)
          expect(Dir.exist?(target_dir)).to be false

          out_of_range_entry = JournalEntry.new(
            date: Date.iso8601('2025-01-10'), total: '10.00',
            lines: [EntryLine.new('supplies', '10.00')]
          )
          out_of_range_j = Journal.new(
            doc_type: 'journal', title: 'Late', short_name: 'late',
            account_code: 'ck.hsbc', debit_or_credit: :debit, items: [out_of_range_entry]
          )
          out_of_range_bs = BookSet.new(
            chart_of_accounts: sample_book_set.chart_of_accounts, journals: [out_of_range_j]
          )
          expect { described_class.write_book_set(out_of_range_bs, target_dir) }
            .to raise_error(DateRangeError)
          expect(Dir.exist?(target_dir)).to be false

          own_entry = JournalEntry.new(
            date: Date.iso8601('2018-01-10'), total: '10.00',
            lines: [EntryLine.new('ck.hsbc', '10.00')]
          )
          own_j = Journal.new(
            doc_type: 'journal', title: 'Own', short_name: 'own',
            account_code: 'ck.hsbc', debit_or_credit: :debit, items: [own_entry]
          )
          own_bs = BookSet.new(chart_of_accounts: sample_book_set.chart_of_accounts, journals: [own_j])
          expect { described_class.write_book_set(own_bs, target_dir) }.not_to output.to_stderr
        end
      end

      it 'rejects padded headers, account names, receipts, and non-round-trippable descriptions' do
        base_chart = {
          title:      'T',
          entity:     'E',
          start_date: Date.iso8601('2020-01-01'),
          end_date:   Date.iso8601('2020-12-31'),
          items:      [Account.new('ck', :asset, 'Checking')],
        }
        expect { described_class.format_chart_of_accounts(ChartOfAccounts.new(**base_chart, title: ' T ')) }
          .to raise_error(Error, /Chart title cannot round-trip/)
        expect { described_class.format_chart_of_accounts(ChartOfAccounts.new(**base_chart, entity: ' E ')) }
          .to raise_error(Error, /Chart entity cannot round-trip/)
        padded_acct_chart = ChartOfAccounts.new(
          **base_chart, items: [Account.new('ck', :asset, ' Checking ')]
        )
        expect { described_class.format_chart_of_accounts(padded_acct_chart) }
          .to raise_error(Error, /Account 'ck' name cannot round-trip/)

        padded_j = Journal.new(
          doc_type: 'journal', title: ' J ', short_name: 'j',
          account_code: 'ck', debit_or_credit: :debit, items: []
        )
        expect { described_class.format_journal(padded_j) }
          .to raise_error(Error, /Journal 'j' title cannot round-trip/)

        bad_desc_journal = Journal.new(
          doc_type:        'journal',
          title:           'J',
          short_name:      'j',
          account_code:    'ck',
          debit_or_credit: :debit,
          items:           [
            JournalEntry.new(
              date:        Date.iso8601('2020-01-01'),
              total:       '10.00',
              lines:       [EntryLine.new('sup', '10.00')],
              description: '123 Main St'
            ),
          ]
        )
        expect { described_class.format_journal(bad_desc_journal) }
          .to raise_error(Error, /cannot round-trip to text \(cannot start with a digit\)/)

        ["bad\0desc", "bad\xFF".b.dup.force_encoding(Encoding::UTF_8), "bad\xFF".b].each do |bad_enc|
          enc_entry = JournalEntry.new(
            date: Date.iso8601('2018-01-05'), total: '10.00',
            lines: [EntryLine.new('supplies', '10.00')], description: bad_enc
          )
          enc_j = Journal.new(
            doc_type: 'journal', title: 'J', short_name: 'j',
            account_code: 'ck.hsbc', debit_or_credit: :debit, items: [enc_entry]
          )
          expect { described_class.format_journal(enc_j) }
            .to raise_error(Error, /valid UTF-8 without NUL bytes/)
          Dir.mktmpdir do |tmp_dir|
            out = File.join(tmp_dir, 'out')
            enc_bs = BookSet.new(chart_of_accounts: sample_book_set.chart_of_accounts, journals: [enc_j])
            expect { described_class.write_book_set(enc_bs, out) }
              .to raise_error(Error, /valid UTF-8 without NUL bytes/)
            expect(Dir.exist?(out)).to be false
          end
        end

        expect { TextBlock.new(text: "# bad\0comment\n") }
          .to raise_error(Error, /valid UTF-8 without NUL bytes/)

        Dir.mktmpdir do |tmp_dir|
          blocker = File.join(tmp_dir, 'not_a_dir')
          File.write(blocker, 'file')
          expect { described_class.write_book_set(sample_book_set, blocker) }
            .to raise_error(Error, /Cannot write text files/)
          expect { described_class.write_book_set(sample_book_set, "#{tmp_dir}/bad\0dir") }
            .to raise_error(Error, /Cannot write text files/)
        end

        [' padded.pdf ', "bad\nreceipt.pdf"].each do |bad_receipt|
          bad_receipt_journal = Journal.new(
            doc_type:        'journal',
            title:           'J',
            short_name:      'j',
            account_code:    'ck',
            debit_or_credit: :debit,
            items:           [
              JournalEntry.new(
                date:     Date.iso8601('2020-01-01'),
                total:    '10.00',
                lines:    [EntryLine.new('sup', '10.00')],
                receipts: [bad_receipt]
              ),
            ]
          )
          expect { described_class.format_journal(bad_receipt_journal) }
            .to raise_error(Error, /receipt cannot round-trip to text/)
        end

        expect { described_class.format_chart_of_accounts('x') }
          .to raise_error(Error, /Expected ChartOfAccounts/)
        expect { described_class.format_journal('x') }
          .to raise_error(Error, /Expected Journal/)
        expect { described_class.write_book_set('x', '/tmp') }
          .to raise_error(Error, /Expected BookSet/)
        expect { described_class.write_book_set(sample_book_set, '') }
          .to raise_error(Error, /Output directory must be a non-empty path/)
      end
    end

    describe 'dev/verify_input_compatibility.rb' do
      let(:script_path) { File.expand_path('../../../../dev/verify_input_compatibility.rb', __dir__) }

      it 'runs dump and round-trip cleanly on sample_data/minimal' do
        dump_out, dump_err, dump_status = Open3.capture3(
          RbConfig.ruby, script_path, 'dump', sample_input_dir, sample_receipt_dir
        )
        expect(dump_status).to be_success, dump_err
        snapshot = JSON.parse(dump_out)
        expect(snapshot.keys).to contain_exactly('chart_of_accounts', 'journals', 'bs_is', 'receipts')
        expect(snapshot['journals'].keys).to eq(%w[ck.hsbc.disb general hsbc_visa])
        expect(snapshot['bs_is']['bal_sheet']['grand_total']).to eq('0.00')

        rt_out, rt_err, rt_status = Open3.capture3(
          RbConfig.ruby, script_path, 'round-trip', sample_input_dir
        )
        expect(rt_status).to be_success, rt_err
        expect(rt_out).to include('OK:')
        expect(rt_out).to include(
          'passed documents JSON/YAML, data JSON/YAML, and text round-trip checks.'
        )

        Dir.mktmpdir do |empty_dir|
          _out, err, status = Open3.capture3(RbConfig.ruby, script_path, 'round-trip', empty_dir)
          expect(status.exitstatus).to eq(1)
          expect(err).to include('FAIL:')
        end
      end
    end
  end
end
