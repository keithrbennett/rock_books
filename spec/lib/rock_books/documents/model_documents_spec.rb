# frozen_string_literal: true

require 'date'
require_relative '../../../../lib/rock_books/documents/book_set'
require_relative '../../../../lib/rock_books/documents/chart_of_accounts'
require_relative '../../../../lib/rock_books/documents/journal'
require_relative '../../../../lib/rock_books/documents/journal_entry'
require_relative '../../../../lib/rock_books/types/account'
require_relative '../../../../lib/rock_books/types/entry_line'
require_relative '../../../../lib/rock_books/types/text_block'

module RockBooks
  RSpec.describe 'Canonical immutable model documents' do
    let(:start_date) { Date.iso8601('2018-01-01') }
    let(:end_date) { Date.iso8601('2018-12-31') }
    let(:tx_date) { Date.iso8601('2018-01-05') }

    let(:chart) do
      ChartOfAccounts.new(
        title:      'Chart of Accounts - 2018',
        entity:     'XYZ Consulting, Inc.',
        start_date: start_date,
        end_date:   end_date,
        items:      [
          TextBlock.new(text: "\n\n# Assets\n\n"),
          Account.new(code: 'ck.hsbc', type: :asset, name: 'HSBC Checking'),
          TextBlock.new(text: "\n\n# Expenses\n\n"),
          Account.new(code: 'supplies', type: :expense, name: 'Supplies'),
          Account.new(code: 'ship.exp', type: :expense, name: 'Shipping'),
          Account.new(code: 'sls.cons', type: :income, name: 'Sales'),
        ]
      )
    end

    describe ChartOfAccounts do
      it 'defaults text_file_name, freezes itself and collections, and includes TextBlocks in equality' do
        expect(chart).to be_frozen
        expect(chart.doc_type).to eq('chart_of_accounts')
        expect(chart.text_file_name).to eq('chart-of-accounts.txt')
        expect(chart.items).to be_frozen
        expect(chart.accounts).to be_frozen
        expect(chart.accounts.map(&:code)).to eq(%w[ck.hsbc supplies ship.exp sls.cons])

        named = described_class.new(
          text_file_name: '2018-chart.txt',
          title:          chart.title,
          entity:         chart.entity,
          start_date:     start_date,
          end_date:       end_date,
          items:          chart.items
        )
        expect(named.text_file_name).to eq('2018-chart.txt')
        expect(named).not_to eq(chart)
        expect(chart.eql?(described_class.new(
          title:      chart.title,
          entity:     chart.entity,
          start_date: start_date,
          end_date:   end_date,
          items:      chart.items
        ))).to be true
        expect(chart.hash).to eq(described_class.new(
          title:      chart.title,
          entity:     chart.entity,
          start_date: start_date,
          end_date:   end_date,
          items:      chart.items
        ).hash)
      end

      it 'validates doc_type, text_file_name, dates, items, and duplicate account codes' do
        valid = {
          title:      'T',
          entity:     'E',
          start_date: start_date,
          end_date:   end_date,
          items:      [Account.new('ck', :asset, 'Checking')],
        }

        expect { described_class.new(**valid, doc_type: 'journal') }
          .to raise_error(Error, /Invalid chart of accounts doc_type/)
        expect { described_class.new(**valid, text_file_name: 'dir/chart.txt') }
          .to raise_error(Error, /Invalid text_file_name/)
        expect { described_class.new(**valid, text_file_name: 'chart.json') }
          .to raise_error(Error, /Invalid text_file_name/)
        expect { described_class.new(**valid, title: '') }
          .to raise_error(Error, /title/)
        expect { described_class.new(**valid, start_date: end_date, end_date: start_date) }
          .to raise_error(Error, /later than its end date/)
        expect { described_class.new(**valid, items: [TextBlock.new(text: "\n")]) }
          .to raise_error(Error, /at least one Account/)
        expect { described_class.new(**valid, items: ['bad']) }
          .to raise_error(Error, /Account or TextBlock/)
        dup_accounts = [Account.new('ck', :asset, 'One'), Account.new('ck', :asset, 'Two')]
        expect { described_class.new(**valid, items: dup_accounts) }
          .to raise_error(Error, /Duplicate account code 'ck'/)
      end
    end

    describe Journal do
      let(:single_entry) do
        JournalEntry.new(
          date:  tx_date,
          total: '25.00',
          lines: [EntryLine.new(account_code: 'supplies', amount: '25.00')]
        )
      end

      let(:split_entry) do
        JournalEntry.new(
          date:  tx_date,
          total: '35.00',
          lines: [
            EntryLine.new(account_code: 'supplies', amount: '25.00'),
            EntryLine.new(account_code: 'ship.exp', amount: '10.00'),
          ]
        )
      end

      let(:negative_entry) do
        JournalEntry.new(
          date:  tx_date,
          total: '-100.00',
          lines: [EntryLine.new(account_code: 'sls.cons', amount: '-100.00')]
        )
      end

      let(:own_account_entry) do
        JournalEntry.new(
          date:  tx_date,
          total: '50.00',
          lines: [EntryLine.new(account_code: 'ck.hsbc', amount: '50.00')]
        )
      end

      it 'expands regular debit-side entries (single, split, negative, own-account)' do
        journal = described_class.new(
          doc_type:        'journal',
          title:           'Checking Disbursements',
          short_name:      'ck.hsbc.disb',
          account_code:    'ck.hsbc',
          debit_or_credit: :debit,
          items:           [
            TextBlock.new(text: "\n"),
            single_entry,
            split_entry,
            negative_entry,
            own_account_entry,
          ]
        )

        expect(journal).to be_frozen
        expect(journal.text_file_name).to eq('ck.hsbc.disb.txt')
        expect(journal.entries).to eq([single_entry, split_entry, negative_entry, own_account_entry])
        expect(journal.expanded_entries).to be_frozen

        expect(journal.expand_entry(single_entry).acct_amounts).to eq([
          AcctAmount.new(tx_date, 'ck.hsbc', '-25.00'),
          AcctAmount.new(tx_date, 'supplies', '25.00'),
        ])
        expect(journal.expand_entry(split_entry).acct_amounts).to eq([
          AcctAmount.new(tx_date, 'ck.hsbc', '-35.00'),
          AcctAmount.new(tx_date, 'supplies', '25.00'),
          AcctAmount.new(tx_date, 'ship.exp', '10.00'),
        ])
        expect(journal.expand_entry(negative_entry).acct_amounts).to eq([
          AcctAmount.new(tx_date, 'ck.hsbc', '100.00'),
          AcctAmount.new(tx_date, 'sls.cons', '-100.00'),
        ])
        # Own-account entry nets out to zero on ck.hsbc.
        own_expanded = journal.expand_entry(own_account_entry)
        expect(own_expanded.acct_amounts).to eq([
          AcctAmount.new(tx_date, 'ck.hsbc', '-50.00'),
          AcctAmount.new(tx_date, 'ck.hsbc', '50.00'),
        ])
        expect(own_expanded.total_for_code('ck.hsbc')).to eql(ZERO)
      end

      it 'expands regular credit-side entries with reversed signs' do
        journal = described_class.new(
          doc_type:        'journal',
          title:           'Sales Receipts',
          short_name:      'sales',
          account_code:    'ck.hsbc',
          debit_or_credit: :credit,
          items:           [single_entry]
        )

        expect(journal.expanded_entries.first.acct_amounts).to eq([
          AcctAmount.new(tx_date, 'ck.hsbc', '25.00'),
          AcctAmount.new(tx_date, 'supplies', '-25.00'),
        ])
      end

      it 'expands general journal entries verbatim without adding a main account' do
        gen_entry = JournalEntry.new(
          date:  tx_date,
          lines: [
            EntryLine.new(account_code: 'supplies', amount: '40.00'),
            EntryLine.new(account_code: 'ck.hsbc', amount: '-40.00'),
          ]
        )
        journal = described_class.new(
          doc_type:   'general_journal',
          title:      'General Journal',
          short_name: 'general',
          items:      [gen_entry]
        )

        expect(journal).to be_frozen
        expect(journal).to be_general_journal
        expect(journal.text_file_name).to eq('general.txt')
        expect(journal.account_code).to be_nil
        expect(journal.debit_or_credit).to be_nil
        expect(journal.expanded_entries.first.acct_amounts).to eq([
          AcctAmount.new(tx_date, 'supplies', '40.00'),
          AcctAmount.new(tx_date, 'ck.hsbc', '-40.00'),
        ])
      end

      it 'validates regular vs general journal invariants and value equality' do
        gen_entry = JournalEntry.new(
          date:  tx_date,
          lines: [EntryLine.new(account_code: 'supplies', amount: '0.00')]
        )
        expect do
          described_class.new(doc_type: 'general_journal', title: 'G', short_name: 'g',
            account_code: 'ck.hsbc', items: [])
        end.to raise_error(Error, /cannot have an account_code/)
        expect do
          described_class.new(doc_type: 'general_journal', title: 'G', short_name: 'g',
            debit_or_credit: :debit, items: [])
        end.to raise_error(Error, /cannot have a debit_or_credit/)
        expect do
          described_class.new(doc_type: 'general_journal', title: 'G', short_name: 'g',
            items: [single_entry])
        end.to raise_error(Error, /cannot have a total/)
        expect do
          described_class.new(doc_type: 'journal', title: 'J', short_name: 'j',
            account_code: 'ck.hsbc', debit_or_credit: :debit, items: [gen_entry])
        end.to raise_error(Error, /must have a total/)
        expect do
          described_class.new(doc_type: 'journal', title: 'J', short_name: 'j',
            debit_or_credit: :debit, items: [])
        end.to raise_error(Error, /requires a non-empty account_code/)
        expect do
          described_class.new(doc_type: 'journal', title: 'J', short_name: 'j',
            account_code: 'ck.hsbc', debit_or_credit: :bogus, items: [])
        end.to raise_error(Error, /must be :debit or :credit/)

        reg_journal = described_class.new(
          doc_type: 'journal', title: 'J', short_name: 'j',
          account_code: 'ck.hsbc', debit_or_credit: :debit, items: []
        )
        gen_journal = described_class.new(
          doc_type: 'general_journal', title: 'G', short_name: 'g', items: []
        )
        expect { reg_journal.expand_entry(gen_entry) }
          .to raise_error(Error, /Cannot expand a general JournalEntry with a regular journal/)
        expect { gen_journal.expand_entry(single_entry) }
          .to raise_error(Error, /Cannot expand a regular JournalEntry with a general_journal/)
      end

      it 'works with JournalData and JournalReport without a chart_of_accounts back-reference' do
        require_relative '../../../../lib/rock_books/reports/data/journal_data'
        require_relative '../../../../lib/rock_books/reports/report_context'

        journal = described_class.new(
          doc_type:        'journal',
          title:           'Checking Journal',
          short_name:      'ck',
          account_code:    'ck.hsbc',
          debit_or_credit: :debit,
          items:           [single_entry]
        )
        book_set = BookSet.new(chart_of_accounts: chart, journals: [journal])
        context = ReportContext.new(book_set)
        data = JournalData.new(journal: journal, context: context).fetch

        expect(data[:code]).to eq('ck.hsbc')
        expect(data[:name]).to eq('HSBC Checking')
        expect(data[:totals]).to eq('ck.hsbc' => BigDecimal('-25.00'), 'supplies' => BigDecimal('25.00'))
      end
    end

    describe BookSet do
      it 'is pure immutable data without run_options and supports equality and expanded queries' do
        entry = JournalEntry.new(
          date:  tx_date,
          total: '25.00',
          lines: [EntryLine.new(account_code: 'supplies', amount: '25.00')]
        )
        journal = Journal.new(
          doc_type:        'journal',
          title:           'Checking',
          short_name:      'ck',
          account_code:    'ck.hsbc',
          debit_or_credit: :debit,
          items:           [entry]
        )

        bs1 = described_class.new(chart_of_accounts: chart, journals: [journal])
        bs2 = described_class.new(chart_of_accounts: chart, journals: [journal])

        expect(bs1).to eq(bs2)
        expect(bs1.eql?(bs2)).to be true
        expect(bs1.hash).to eq(bs2.hash)
        expect(bs1.journals).to be_frozen
        expect(bs1).not_to respond_to(:run_options)
        expect(bs1).not_to respond_to(:all_reports)
        expect(bs1.all_entries.map(&:doc_short_name)).to eq(['ck'])
        expect(bs1.all_acct_amounts.map(&:code)).to eq(%w[ck.hsbc supplies])

        expect { described_class.new(chart_of_accounts: 'bad', journals: []) }
          .to raise_error(Error, /must be a ChartOfAccounts/)
        expect { described_class.new(chart_of_accounts: chart, journals: ['bad']) }
          .to raise_error(Error, /Array of Journal/)
      end
    end
  end
end
