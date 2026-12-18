# frozen_string_literal: true

require 'tempfile'
require 'tmpdir'
require_relative 'spec_helper'
require_relative 'samples'
require_relative '../lib/rock_books/documents/journal'
require_relative '../lib/rock_books/text/journal_parser'

module RockBooks
  RSpec.describe RockBooks::Journal do
    let(:test_date) { Date.iso8601('2018-05-13') }

    let(:chart_of_accounts) do
      ChartOfAccounts.from_file(
        File.join(File.dirname(__FILE__), 'samples', 'chart_of_accounts.txt'))
    end

    let(:fn_journal_from_string) { ->(string) { described_class.from_string(chart_of_accounts, string) } }

    # Builds a complete journal text snippet with default required headers so specs
    # focusing on one behavior do not repeat boilerplate directives.
    def journal_text(body = '', doc_type: 'journal', title: 'Test Journal', short_name: 'test',
      account_code: 'ck.hsbc', debit_or_credit: nil, date_prefix: nil)
      header = []
      header << "@doc_type: #{doc_type}" if doc_type
      header << "@title: #{title}" if title
      header << "@short_name: #{short_name}" if short_name
      header << "@account_code: #{account_code}" if account_code
      header << "@debit_or_credit: #{debit_or_credit}" if debit_or_credit
      header << "@date_prefix: #{date_prefix}" if date_prefix
      return "#{header.join("\n")}\n" if body.empty?

      "#{header.join("\n")}\n#{body}"
    end

    it 'can be instantiated with complete headers and is frozen' do
      journal = fn_journal_from_string.(journal_text)
      expect(journal).to be_a(described_class)
      expect(journal).to be_frozen
    end

    it 'can read its title, doc_type, short_name, and account_code' do
      title = 'ABC Checking Account'
      journal = fn_journal_from_string.(journal_text(title: title, account_code: 'ck.hsbc'))
      expect(journal.title).to eq(title)
      expect(journal.doc_type).to eq('journal')
      expect(journal.short_name).to eq('test')
      expect(journal.account_code).to eq('ck.hsbc')
    end

    it 'uses @date_prefix to resolve shortened dates and does not retain date_prefix on Journal' do
      data = journal_text("05-13 10.00 supplies\n", date_prefix: '2018-')
      journal = fn_journal_from_string.(data)
      expect(journal.entries.first.date).to eq(test_date)
      expect(journal).not_to respond_to(:date_prefix)
    end

    it 'shows the correct form when the doc_type directive is malformed or misspelled' do
      ['@doctype: journal', '@document_type: journal', '@doctype journal', 'doc_type: journal'].each do |line|
        message = /Malformed directive '#{line}' \(line 1\).*'@doc_type: value'/
        data = "#{line}\n#{journal_text(doc_type: nil)}"
        expect { described_class.from_string(chart_of_accounts, data) }
          .to raise_error(RockBooks::Error, message), line
      end
    end

    it 'skips a byte order mark at the beginning of a file' do
      Tempfile.create(['journal', '.txt']) do |file|
        file.write("\uFEFF#{journal_text}")
        file.close
        expect(described_class.from_file(chart_of_accounts, file.path).doc_type).to eq('journal')
      end
    end

    it 'rejects an invalid or duplicate doc_type' do
      data = "#{journal_text(doc_type: 'general_journal', account_code: nil)}@doc_type: jornal\n"
      expect { described_class.from_string(chart_of_accounts, data) }
        .to raise_error(MultipleErrors, /Duplicate @doc_type.*Invalid journal @doc_type value 'jornal'/m)
    end

    it 'correctly parses a journal entry without a split and without a description' do
      data = journal_text("#{test_date} 333.33  loan.to.sh\n")
      journal = fn_journal_from_string.(data)
      journal_entry = journal.entries.first
      expect(journal_entry.date).to eq(test_date)
      expect(journal_entry.total).to eql(BigDecimal('333.33'))
      expect(journal_entry.lines).to eq([EntryLine.new(account_code: 'loan.to.sh', amount: '333.33')])

      expected = [
        AcctAmount.new(test_date, 'ck.hsbc', -333.33),
        AcctAmount.new(test_date, 'loan.to.sh', 333.33),
      ]
      expect(journal.expanded_entries.first.acct_amounts).to eq(expected)
    end

    it 'can include a 1-line description' do
      description = 'Office Depot - Stapler, Shredder, Vacuum Cleaner'
      data = journal_text("2018-05-13 14.79  supplies\n#{description}\n2018-05-14  32.11  ship.exp\n")
      journal = fn_journal_from_string.(data)
      expect(journal.entries.first.description).to eq(description)
    end

    it 'can include a 2-line description' do
      description = "Office Depot - Stapler, Shredder, Vacuum Cleaner,\nPrinter paper, pens"
      data = journal_text("2018-05-13 14.79  ship.exp\n#{description}\n2018-05-14  32.11  supplies\n")
      journal = fn_journal_from_string.(data)
      expect(journal.entries.first.description).to eq(description)
    end

    it 'can produce an array of all the AcctAmounts for the journal' do
      data = journal_text("01  1.00  loan.to.sh\n", date_prefix: '2018-05-')
      journal = fn_journal_from_string.(data)
      expected = [
        AcctAmount.new(Date.iso8601('2018-05-01'), 'ck.hsbc',   -1.00),
        AcctAmount.new(Date.iso8601('2018-05-01'), 'loan.to.sh', 1.00),
      ]
      expect(journal.acct_amounts).to eq(expected)
    end

    it 'can produce totals by account' do
      data = journal_text(
        "2018-05-13 1.00  supplies\n2018-05-14  10.00  ship.exp\n" \
        "2018-05-14  20.00  misc.exp\n\n2018-05-14  100.00  misc.exp\n"
      )
      journal = fn_journal_from_string.(data)
      totals = journal.totals_by_account
      expect(totals['ck.hsbc']).to eq(-131.00)
      expect(totals['supplies']).to eq(1.00)
      expect(totals['ship.exp']).to eq(10.00)
      expect(totals['misc.exp']).to eq(120.00)
    end

    it "raises an error when a journal's main account code does not exist" do
      data = journal_text("2018-05-13 1.00  ship.exp\n", account_code: '666')
      expect do
        suppress_output { fn_journal_from_string.(data) }
      end.to raise_error(AccountNotFoundError)
    end

    it "raises an error when an entry's account code does not exist" do
      data = journal_text("2018-05-13 1.00  666\n")
      expect do
        suppress_output { fn_journal_from_string.(data) }
      end.to raise_error(AccountNotFoundError)
    end

    describe 'reporting of multiple errors' do
      let(:errors_for) do
        ->(data) do
          fn_journal_from_string.(data)
          []
        rescue RockBooks::Error => e
          e.errors
        end
      end

      it 'reports the errors of all lines, in order' do
        errors = errors_for.(journal_text(<<~BODY, debit_or_credit: 'neither'))
          2018-02-30 1.00 supplies
          2018-05-01 1.00 nosuch
          @bogus: x
          2018-05-02 1.00 supplies
        BODY
        expect(errors.map(&:message)).to match([
          /Invalid @debit_or_credit/, /2018-02-30.*line 6/, /'nosuch'.*line #7/,
          /Unrecognized directive.*line 8/
        ])
      end

      it 'does not report the consequences of an error as more errors' do
        errors = errors_for.(journal_text(
          "2018-05-01 1.00 supplies\n2018-02-30 1.00 supplies\nText\n",
          account_code: 'nosuch'
        ))
        expect(errors.map(&:message)).to match([/'nosuch'.*line #4/, /2018-02-30/])

        errors = errors_for.(journal_text(
          "2018-05-01 1.00 supplies\n2018-05-02 1.00 supplies\n2018-02-30 1.00 supplies\n",
          account_code: nil
        ))
        expect(errors.map(&:message)).to match([/@account_code/, /2018-02-30/])
      end
    end

    it 'rejects header directives (other than @date_prefix) that repeat or appear after entries' do
      data = journal_text(
        "2018-05-01 ck.hsbc 1.00 supplies -1.00\n@doc_type: journal\n" \
        "2018-05-02 ck.hsbc 1.00 supplies -1.00\n",
        doc_type:     'general_journal',
        account_code: nil
      )
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, /@doc_type directive must appear before.*Duplicate @doc_type/m)
    end

    it 'reports an invalid @date_prefix once, not for each entry' do
      %w[2O18- 2018 2018-05 2018-13- 2018-5-].each do |prefix|
        data = journal_text("05-01 1.00 supplies\n05-02 1.00 supplies\n", date_prefix: prefix)
        expect { fn_journal_from_string.(data) }
          .to raise_error(RockBooks::Error, /\AInvalid @date_prefix value '#{prefix}' \(line 5\)/), prefix
      end

      # Dates are checked again once there is a valid prefix.
      data = journal_text("05-01 1.00 supplies\n@date_prefix: 2018-\n02-30 1.00 supplies\n",
        date_prefix: 'x')
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, /2 errors.*@date_prefix value 'x'.*2018-02-30/m)
    end

    it 'checks dates using the value of a misspelled @date_prefix' do
      data = journal_text("@date_prefx: 2018-\n05-01 1.00 supplies\n02-30 1.00 supplies\n")
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, /2 errors.*Unrecognized directive.*2018-02-30/m)
    end

    it 'does not report dates that depend on a misspelled @date_prefix with an invalid value' do
      data = journal_text("@date_prefx: 2018-05\n01 1.00 supplies\n02 1.00 supplies\n")
      expect { fn_journal_from_string.(data) }.to raise_error(RockBooks::Error, /\AUnrecognized directive/)
    end

    it 'does not use the value of an unrelated unrecognized directive as the date prefix' do
      ['bogus: 2017-', 'receipt_prefix: 2017-', 'date_paid: 2017-', 'date_printed: 2017-',
        'date_prepaid: 2017-', 'date_prefixes: 2017-', 'file_prefix: v2'].each do |directive|
        data = journal_text("@#{directive}\n05-01 1.00 supplies\n02-30 1.00 supplies\n",
          date_prefix: '2018-')
        expect { fn_journal_from_string.(data) }
          .to raise_error(MultipleErrors, /\A2 errors.*Unrecognized directive.*2018-02-30/m), directive
      end
    end

    it 'reports an omitted total when the account code is a word' do
      expect { fn_journal_from_string.(journal_text("2018-05-01 supplies 1.00\n")) }
        .to raise_error(RockBooks::Error, /\ATotal amount is missing before account 'supplies'.*line 5/)
    end

    it 'reports a missing @date_prefix once, still checking complete dates' do
      data = journal_text("05-01 1.00 supplies\n05-02 1.00 supplies\n2018-02-30 1.00 supplies\n")
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, /\A2 errors.*'05-01' is incomplete.*line 5.*2018-02-30/m)
    end

    it 'rejects malformed directives both before and after entries, still using a date prefix value' do
      [
        '@date_prefix 2018-', '@date_prefix : 2018-', 'date_prefix: 2018-', '@date_prefx 2018-',
        '@prefix 2018-', '@Date_Prefix 2018-', 'DATE_PREFIX: 2018-', 'date_prefx: 2018-',
        'date-prefix: 2018-', '@date_prefix2018-', 'date_prefix 2018-', 'date_prefx 2018-',
        'date-prefix 2018-', 'dateprefix 2018-', '@date_perfix 2018-', 'prefix 2018-', 'Prefix: 2018-'
      ].each do |line|
        before = journal_text("#{line}\n05-01 1.00 supplies\n02-30 1.00 supplies\n")
        after = journal_text("2018-05-01 1.00 supplies\n#{line}\n02-30 1.00 supplies\n")
        [before, after].each do |data|
          expect { fn_journal_from_string.(data) }
            .to raise_error(MultipleErrors, /\A2 errors.*Malformed directive '#{line}'.*2018-02-30/m), line
        end
      end
    end

    it 'rejects malformed directives in any letter case' do
      ['@Account_Code ck.hsbc', 'SHORT_NAME: ck', '@Title X'].each do |line|
        data = journal_text("2018-05-01 1.00 supplies\n#{line}\n")
        expect { fn_journal_from_string.(data) }
          .to raise_error(Error, /\AMalformed directive '#{line}'/), line
      end
    end

    it 'reports both the placement and the value of an invalid @short_name' do
      data = journal_text("2018-05-01 1.00 supplies\n@short_name: a/b\n", short_name: nil)
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, %r{\A2 errors.*must appear before.*short_name 'a/b'}m)
    end

    it 'accepts description text that only resembles a directive' do
      text = "title: Some Book\nPrefix: Dr.\n@prefixes\nDate prepared: 2018-05-01\n" \
        "date_prepared: today\ndate_printed 2018\n@date_prawn soup\n@date_prefixes are fun\n" \
        '@titles and more'
      journal = fn_journal_from_string.(journal_text("2018-05-01 1.00 supplies\n#{text}\n"))
      expect(journal.entries.first.description).to eq(text)
    end

    it 'reports other text starting with @ before the first entry only once' do
      data = journal_text("@mention someone\n@another thing\n")
      expect { fn_journal_from_string.(data) }
        .to raise_error(Error, /\AEntry for this description cannot be found \(line 5\)/)
    end

    it 'reports an omitted total and the misspelled account following it' do
      ['supplis 1.00', 'supplis 5'].each do |tokens|
        expect { fn_journal_from_string.(journal_text("2018-05-01 #{tokens}\n")) }
          .to raise_error(MultipleErrors, /\A2 errors.*mean 'supplies'.*Total amount is missing/m), tokens
      end
    end

    it 'checks complete dates even if the date prefix is rejected' do
      data = journal_text("05-01 1.00 supplies\n2018-02-30 1.00 supplies\n", date_prefix: 'x')
      expect { fn_journal_from_string.(data) }
        .to raise_error(MultipleErrors, /\A2 errors.*Invalid @date_prefix.*2018-02-30/m)

      malformed_date = journal_text("2018-5-01 1.00 supplies\n", date_prefix: 'x')
      expect { fn_journal_from_string.(malformed_date) }
        .to raise_error(MultipleErrors, /\A2 errors.*Invalid @date_prefix.*2018-5-01/m)
    end

    it 'reports a misspelled @date_prefix with no value only once' do
      data = journal_text("@date_prefx:\n05-01 1.00 supplies\n")
      expect { fn_journal_from_string.(data) }.to raise_error(Error, /\AUnrecognized directive/)
    end

    it 'returns nil journal in ParseResult when an entry date is unknown due to rejected @date_prefix' do
      collector = ErrorCollector.new
      lines = [
        '@doc_type: journal', '@title: T', '@short_name: s', '@account_code: ck.hsbc',
        '@date_prefix: x', '05-01 1.00 supplies'
      ]
      result = Text::JournalParser.parse(chart_of_accounts, lines, error_collector: collector)
      expect(result.journal).to be_nil
      expect(collector.errors.size).to eq(1)
    end

    it 'reports text before the first entry only once' do
      data = journal_text("O5-01 1.00 supplies\nText\nReceipt: x.pdf\n2018-05-02 1.00 supplies\n")
      expect { fn_journal_from_string.(data) }
        .to raise_error(RockBooks::Error, /\AEntry for this description cannot be found \(line 5\)/)
    end

    it 'omits the missing main account from the tokens shown in other errors' do
      ['9.00 supplies 1.00 ship.exp', 'xx supplies'].each do |tokens|
        expect { fn_journal_from_string.(journal_text("2018-05-01 #{tokens}\n", account_code: nil)) }
          .to raise_error(MultipleErrors) { |error| expect(error.message).not_to include('nil') }
      end
    end

    it 'suggests similar account codes when an account code does not exist' do
      message_for = ->(data) do
        suppress_output { fn_journal_from_string.(data) }
      rescue AccountNotFoundError => e
        e.message
      end

      expect(message_for.(journal_text(account_code: 'ck.hsb'))).to end_with(". Did you mean 'ck.hsbc'?")
      expect(message_for.(journal_text("2018-05-13 1.00  supplis\n")))
        .to end_with(". Did you mean 'supplies'?")
      expect(message_for.(journal_text("2018-05-13 1.00  tr.m.x\n")))
        .to end_with(". Did you mean 'tr.m.e' or 'tr.m.i'?")
      expect(message_for.(journal_text(account_code: 'zzzzz'))).to end_with("Line: '@account_code: zzzzz'")
    end

    it 'limits the number of similar account codes suggested' do
      account_lines = (1000..1039).map { |code| "#{code} E Expense #{code}" }
      chart = ChartOfAccounts.from_string(<<~CHART)
        @doc_type: chart_of_accounts
        @title: Numeric
        @entity: Test
        @start_date: 2018-01-01
        @end_date: 2018-12-31
        #{account_lines.join("\n")}
      CHART
      expect(chart.similar_codes('100').size).to be > AccountNotFoundError::MAX_SUGGESTIONS

      expect { suppress_output { described_class.from_string(chart, journal_text(account_code: '100')) } }
        .to raise_error(AccountNotFoundError) { |error|
          suggestions = error.message[/Did you mean (.*)\?/, 1].split(' or ')
          expect(suggestions.size).to eq(AccountNotFoundError::MAX_SUGGESTIONS)
        }
    end

    it 'totals exactly without float drift and rejects sub-cent amounts' do
      data = journal_text("01  0.30  ship.exp  0.10  supplies  0.20\n", date_prefix: '2018-05-')
      journal = fn_journal_from_string.(data)
      expect(journal.total_amount).to eq(BigDecimal('0'))
      expect(journal.total_amount).to be_a(BigDecimal)
      expect(journal.expanded_entries.first.balanced?).to be true

      ten_dimes = journal_text("2018-05-01  0.10  supplies\n" * 10)
      ten_dimes_journal = fn_journal_from_string.(ten_dimes)
      supplies_total = ExpandedEntry.total_for_code(ten_dimes_journal.expanded_entries, 'supplies')
      expect(supplies_total).to eql(BigDecimal('1.00'))

      sub_cent = journal_text("2018-05-01  0.30  ship.exp  0.10  supplies  0.20001\n")
      expect { fn_journal_from_string.(sub_cent) }
        .to raise_error(RockBooks::Error, /Amount '0\.20001' has more than 2 decimal places.*line 5/)
    end

    it 'raises the correct negative error when an unbalanced transaction is specified in debit journal' do
      data = journal_text("01  100.00  ship.exp  10.00\n", date_prefix: '2018-05-', debit_or_credit: 'debit')
      expect { suppress_output { fn_journal_from_string.(data) } }
        .to raise_error(TransactionNotBalancedError) do |error|
          expect(error.discrepancy).to eql(BigDecimal('-90'))
        end
    end

    it 'raises the correct positive error when an unbalanced transaction is specified in credit journal' do
      data = journal_text("01  100.00  ship.exp  10.00\n", date_prefix: '2018-05-', debit_or_credit: 'credit')
      expect { suppress_output { fn_journal_from_string.(data) } }
        .to raise_error(TransactionNotBalancedError) do |error|
          expect(error.discrepancy).to eql(BigDecimal('90'))
        end
    end

    it 'inherits the debit/credit state of the main account when not specified in the journal' do
      data = journal_text("2018-05-01  100.00  ship.exp  100.00\n")
      journal = fn_journal_from_string.(data)
      expect(journal.debit_or_credit).to eq(:debit)
    end

    it 'extracts Receipt: lines out of description, drops blank Receipt: lines, and raises on orphan text' do
      data = journal_text("2018-05-01 10.00 supplies\nStaples\nReceipt: 05/staples.pdf\nReceipt:\n",
        short_name: 'ck')
      journal = fn_journal_from_string.(data)
      entry = journal.entries.first
      expect(entry.description).to eq('Staples')
      expect(entry.receipts).to eq(['05/staples.pdf'])
      expect(entry.description_with_receipts).to eq("Staples\nReceipt: 05/staples.pdf\n")

      expect { suppress_output { fn_journal_from_string.(journal_text("orphan description\n")) } }
        .to raise_error(RockBooks::Error, /Entry for this description cannot be found.*line 5/)
    end

    it 'supports entries_in_documents, acct_amounts_in_documents with filters, to_s, and ==' do
      j1 = fn_journal_from_string.(journal_text("2018-05-02 20.00 supplies\n", short_name: 'ck1'))
      j2 = fn_journal_from_string.(journal_text("2018-05-01 10.00 ship.exp\n", short_name: 'ck2'))
      j1_dup = fn_journal_from_string.(journal_text("2018-05-02 20.00 supplies\n", short_name: 'ck1'))

      expect(j1 == j1_dup).to be true
      expect(j1.to_s).to include('ck.hsbc')

      all_entries = described_class.entries_in_documents([j1, j2])
      expect(all_entries.map(&:doc_short_name)).to eq(%w[ck2 ck1])

      filtered_entries = described_class.entries_in_documents([j1, j2],
        filter: ->(e) { e.doc_short_name == 'ck1' })
      expect(filtered_entries.size).to eq(1)

      filtered_amounts = described_class.acct_amounts_in_documents([j1, j2],
        acct_amounts_filter: AcctAmountFilters.account_code('supplies'))
      expect(filtered_amounts.map(&:code)).to eq(['supplies'])
      expect(filtered_amounts.map(&:amount)).to eq([20.0])
    end

    it 'takes the entries_in_documents and acct_amounts_in_documents filters as keywords' do
      journal = fn_journal_from_string.(
        journal_text("2018-05-02 20.00 supplies\n2018-05-03 30.00 ship.exp\n", short_name: 'ck1')
      )
      later_entries = ->(entry) { entry.date == Date.iso8601('2018-05-03') }
      supplies = AcctAmountFilters.account_code('supplies')

      amounts = described_class.acct_amounts_in_documents([journal], entries_filter: later_entries)
      expect(amounts.map(&:code)).to contain_exactly('ck.hsbc', 'ship.exp')
      both = described_class.acct_amounts_in_documents([journal], entries_filter: later_entries,
        acct_amounts_filter: supplies)
      expect(both).to be_empty

      expect { described_class.entries_in_documents([], ->(_e) { true }) }.to raise_error(ArgumentError)
      expect { described_class.acct_amounts_in_documents([], nil, supplies) }.to raise_error(ArgumentError)
    end

    it 'parses indented directives correctly' do
      data = [
        '  @doc_type: general_journal',
        '  @title: Indented',
        '  @short_name: ind',
        '  2018-05-01 ck.hsbc 10.00 supplies -10.00',
      ].join("\n")
      journal = described_class.from_string(chart_of_accounts, data)
      expect(journal.doc_type).to eq('general_journal')
      expect(journal.title).to eq('Indented')
      expect(journal.short_name).to eq('ind')
      expect(journal.entries.size).to eq(1)
    end

    it 'rejects invalid @debit_or_credit, unsafe @short_name, and unknown @ directives' do
      expect do
        suppress_output { fn_journal_from_string.(journal_text(debit_or_credit: 'Debit')) }
      end.to raise_error(RockBooks::Error, /Invalid @debit_or_credit/)

      expect do
        suppress_output { fn_journal_from_string.(journal_text(short_name: '../../evil')) }
      end.to raise_error(RockBooks::Error, /Journal short_name/)

      expect do
        suppress_output { fn_journal_from_string.(journal_text(short_name: '.hidden')) }
      end.to raise_error(RockBooks::Error, /Journal short_name/)

      expect do
        suppress_output do
          fn_journal_from_string.(journal_text("2018-05-01 10.00 supplies\n@foo-bar: ck.hsbc\n"))
        end
      end.to raise_error(RockBooks::Error, /Unrecognized directive.*line 6/)

      expect do
        fn_journal_from_string.(journal_text("2018-05-01 10.00 supplies\n@short_name: late\n",
          short_name: nil))
      end.to raise_error(RockBooks::Error, /@short_name directive must appear before.*line 5/)
    end

    it 'allows description lines starting with @ when not shaped like directives' do
      data = journal_text("2018-05-01 10.00 supplies\n@TODO ask accountant\n@10:30 lunch\n")
      journal = fn_journal_from_string.(data)
      expect(journal.entries.first.description).to eq("@TODO ask accountant\n@10:30 lunch")
    end

    it 'ensures specific error classes inherit from RockBooks::Error' do
      expect(AccountNotFoundError < RockBooks::Error).to be true
      expect(DateRangeError < RockBooks::Error).to be true
      expect(IncorrectSequenceError < RockBooks::Error).to be true
      expect(TransactionNotBalancedError < RockBooks::Error).to be true
      err = DateRangeError.new(date: Date.iso8601('2020-01-01'),
        start_date: Date.iso8601('2019-01-01'), end_date: Date.iso8601('2019-12-31'))
      expect(err.message).to include('2020-01-01 is not within')
      dates = %w[2020-01-01 2019-01-01 2019-12-31].map { |s| Date.iso8601(s) }
      expect { DateRangeError.new(*dates) }.to raise_error(ArgumentError)
      expect { DateRangeError.new(date: dates[0], start_date: dates[1]) }
        .to raise_error(ArgumentError, /missing keyword: :end_date/)

      Dir.mktmpdir do |dir|
        acct_err_file = File.join(dir, 'bad_acct.txt')
        File.write(acct_err_file,
          "@doc_type: journal\n@title: T\n@short_name: s\n@account_code: no_such_acct\n")
        expect { described_class.from_file(chart_of_accounts, acct_err_file) }
          .to raise_error(AccountNotFoundError, /journal 's' in '.*bad_acct\.txt', line #4/)

        seq_err_file = File.join(dir, 'bad_seq.txt')
        File.write(seq_err_file,
          "@doc_type: general_journal\n@title: G\n@short_name: gen\n2018-05-01 ck.hsbc\n")
        expect { described_class.from_file(chart_of_accounts, seq_err_file) }
          .to raise_error(IncorrectSequenceError, /journal 'gen' in '.*bad_seq\.txt', line #4/)
      end
    end
  end
end
