# frozen_string_literal: true

require 'tmpdir'
require_relative '../lib/rock_books/documents/chart_of_accounts'
require_relative '../lib/rock_books/types/account'

module RockBooks
  RSpec.describe RockBooks::ChartOfAccounts do
    let(:sample_title) { '2019 Chart of Accounts' }
    let(:doc_type)     { 'chart_of_accounts' }
    let(:entity)       { 'XYZ Corporation' }
    let(:start_date)   { '2019-01-01' }
    let(:end_date)     { '2019-12-31' }
    let(:sample_code)  { 'ck.knox' }
    let(:sample_type)  { 'A' }
    let(:sample_name)  { 'Checking Account - Knox Bank' }

    let(:sample_text) do
      <<~HEREDOC
        @title:       #{sample_title}
        @doc_type:    #{doc_type}
        @entity:      #{entity}
        @start_date:  #{start_date}
        @end_date:    #{end_date}

        #{sample_code}  #{sample_type}  #{sample_name}
      HEREDOC
    end

    let(:sample_chart) { described_class.from_string(sample_text) }

    it 'can be instantiated with a string' do
      expect(sample_chart).to be_a(described_class)
    end

    it 'takes filespec as a keyword in ChartOfAccountsParser.parse, rejecting it positionally' do
      lines = sample_text.split("\n")
      expect { Text::ChartOfAccountsParser.parse([], filespec: 'chart.txt') }
        .to raise_error(RockBooks::Error, /in 'chart\.txt' lacks required fields/)
      expect { Text::ChartOfAccountsParser.parse(lines, 'chart.txt') }.to raise_error(ArgumentError)
    end

    it 'reports all errors, without reporting what the lines in error define as missing' do
      data = sample_text.sub(start_date, '2019-02-30').sub(" #{sample_type} ", ' Z ') + "@bogus: x\n"
      expect { described_class.from_string(data) }.to raise_error(MultipleErrors) { |error|
        expect(error.errors.map(&:message))
          .to match([/Invalid date '2019-02-30'/, /Account type of Z/, /Unrecognized directive/])
      }
    end

    it 'can read its title' do
      expect(sample_chart.title).to eq(sample_title)
    end

    it 'correctly handles doc_type' do
      expect(sample_chart.doc_type).to eq('chart_of_accounts')
    end

    it 'rejects an invalid, malformed, duplicate, or late doc_type without also reporting it as missing' do
      { 'jornal' => /Invalid.*'jornal' \(line 8\)/, 'journal' => /Invalid.*'journal' \(line 8\)/ }
        .each do |type, message|
          expect { described_class.from_string("#{sample_text}@doc_type: #{type}\n") }
            .to raise_error(RockBooks::Error, message)
        end
      expect { described_class.from_string("#{sample_text}@doc_type chart_of_accounts\n") }
        .to raise_error(RockBooks::Error, /Malformed directive.*line 8/)

      without_type = sample_text.lines.grep_v(/@doc_type/).join
      ['@doc_type: jornal', '@doctype: chart_of_accounts'].each do |line|
        expect { described_class.from_string("#{line}\n#{without_type}") }
          .to raise_error(RockBooks::Error) { |error| expect(error.errors.size).to eq(1) }
      end
    end

    it 'can read an account code and name' do
      expect(sample_chart.accounts).to eq([Account.new(sample_code, :asset, sample_name)])
    end

    it 'can produce a report string' do
      report_string = sample_chart.report_string
      expect(report_string).to include(sample_title)
      expect(report_string).to include(sample_code)
      expect(report_string).to include(sample_name)
    end

    it 'can look up a name by a code' do
      expect(sample_chart.name_for_code(sample_code)).to eq(sample_name)
    end

    it 'does not choke on empty or comment lines' do
      data = "#{sample_text}\n\n\n\n201 L Loan Payable\n301 O Retained Earnings\n#\n#\n"
      chart = described_class.from_string(data)
      expect(chart.accounts.size).to eq(3)  # sample text plus 2 specified here
    end

    it 'can handle a final line without a line ending' do
      chart = described_class.from_string(sample_text.chomp.chomp.chomp)
      expect(chart.name_for_code(sample_code)).to eq(sample_name)
    end

    it 'correctly determines the account type of the account' do
      expect(sample_chart.type_for_code(sample_code)).to eq(:asset)
    end

    it 'correctly determines whether or not an account code is included' do
      expect(sample_chart.include?(sample_code)).to be(true)
      expect(sample_chart.include?('aaa')).to be(false)
    end

    it 'looks up the account for a code, returning nil for an unknown code' do
      account = sample_chart.account_for_code(sample_code)
      expect(account.code).to eq(sample_code)
      expect(account.name).to eq(sample_name)
      expect(sample_chart.account_for_code('aaa')).to be_nil
    end

    it 'freezes its accounts so they cannot disagree with the code lookup' do
      account = sample_chart.accounts.first
      expect(sample_chart.accounts).to be_frozen
      expect(account).to be_frozen
      expect(account).not_to respond_to(:code=)
      expect { account.code << 'X' }.to raise_error(FrozenError)
      expect { account.name << 'X' }.to raise_error(FrozenError)
      expect(sample_chart.account_for_code(sample_code)).to equal(account)
    end

    it 'keeps parsing out of ChartOfAccounts and private on ChartOfAccountsParser' do
      expect(sample_chart).not_to respond_to(:parse_line)
      parser = Text::ChartOfAccountsParser.new([])
      %i[parse_line parse_lines parse_date check_for_missing_fields].each do |method_name|
        expect(parser.private_methods).to include(method_name)
      end
    end

    it 'validates required fields, account code format, and debit/credit polarity for all account types' do
      expect { described_class.from_string("@title: Missing Fields\n") }
        .to raise_error(RockBooks::Error, /lacks required fields/)

      expect { described_class.from_string(sample_text.sub(sample_title, '')) }
        .to raise_error(RockBooks::Error, /lacks required fields: title/)

      no_accounts_text = sample_text.lines[0..-2].join
      expect { described_class.from_string(no_accounts_text) }
        .to raise_error(RockBooks::Error, /lacks required fields: accounts/)

      Dir.mktmpdir do |dir|
        chart_path = File.join(dir, 'bad_chart.txt')
        File.write(chart_path, "@title: Only Title\n")
        expect { described_class.from_file(chart_path) }
          .to raise_error(RockBooks::Error, /in '.*bad_chart\.txt' lacks required fields/)
      end

      expect { suppress_output { described_class.from_string("#{sample_text}bad Z Invalid Type\n") } }
        .to raise_error(RockBooks::Error, /Account type of Z not valid.*line 8/)

      expect { suppress_output { described_class.from_string("#{sample_text}bad! A Invalid Code\n") } }
        .to raise_error(RockBooks::Error, /may only contain.*line 8/)

      expect { suppress_output { described_class.from_string("#{sample_text}#{sample_code} L Duplicate\n") } }
        .to raise_error(RockBooks::Error,
          /Duplicate account code '#{sample_code}'.*\(line 8\); first defined on line 7/)

      expect { suppress_output { described_class.from_string("#{sample_text}malformed_only_code\n") } }
        .to raise_error(RockBooks::Error, /Malformed account line.*line 8/)

      expect { suppress_output { described_class.from_string("#{sample_text}@bogus-dir: val\n") } }
        .to raise_error(RockBooks::Error, /Unrecognized directive.*line 8/)

      indented_chart = described_class.from_string([
        '  @title: Indented Chart',
        '  @doc_type: chart_of_accounts',
        '  @entity: Indented Corp',
        '  @start_date: 2019-01-01',
        '  @end_date: 2019-12-31',
        '  ck A Checking',
      ].join("\n"))
      expect(indented_chart.title).to eq('Indented Chart')
      expect(indented_chart.accounts.map(&:code)).to eq(['ck'])

      expect { described_class.from_string("#{sample_text}@entity: Final Corp\n") }
        .to raise_error(MultipleErrors, /must appear before any accounts.*Duplicate @entity/m)

      expect { described_class.from_string(sample_text.sub(start_date, '2019-99-99')) }
        .to raise_error(RockBooks::Error, /Invalid date '2019-99-99'.*line 4/)

      expect { Account.new('bad code1', :asset, 'Invalid Space') }
        .to raise_error(RockBooks::Error, /may only contain/)
      expect(AccountType.symbol_to_type(:liability)).to eq(AccountType::LIABILITY)

      full_chart = described_class.from_string(<<~CHART)
        @title: Full
        @doc_type: chart_of_accounts
        @entity: Test
        @start_date: 2019-01-01
        @end_date: 2019-12-31
        a1 A Cash
        l1 L Loan
        o1 O Equity
        i1 I Sales
        e1 E Rent
      CHART

      expect(full_chart.debit_or_credit_for_code('a1')).to eq(:debit)
      expect(full_chart.debit_or_credit_for_code('e1')).to eq(:debit)
      expect(full_chart.debit_or_credit_for_code('l1')).to eq(:credit)
      expect(full_chart.debit_or_credit_for_code('o1')).to eq(:credit)
      expect(full_chart.debit_or_credit_for_code('i1')).to eq(:credit)

      word_chart = described_class.from_string(<<~CHART)
        @title: Word Types
        @doc_type: chart_of_accounts
        @entity: Test
        @start_date: 2019-01-01
        @end_date: 2019-12-31
        a1 asset Cash
        l1 Liability Loan
        e1 equity Owner Equity
        e2 EQUITY Retained Earnings
        i1 income Sales
        x1 expense Rent
      CHART
      expect(word_chart.type_for_code('a1')).to eq(:asset)
      expect(word_chart.type_for_code('l1')).to eq(:liability)
      expect(word_chart.type_for_code('e1')).to eq(:equity)
      expect(word_chart.type_for_code('e2')).to eq(:equity)
      expect(word_chart.type_for_code('i1')).to eq(:income)
      expect(word_chart.type_for_code('x1')).to eq(:expense)
      expect { full_chart.debit_or_credit_for_code('missing') }
        .to raise_error(RockBooks::Error, /Unexpected type/)
      expect(full_chart.account_codes_of_type(:asset)).to eq(['a1'])
      expect(full_chart == described_class.from_string(<<~CHART)).to be true
        @title: Full
        @doc_type: chart_of_accounts
        @entity: Test
        @start_date: 2019-01-01
        @end_date: 2019-12-31
        a1 A Cash
        l1 L Loan
        o1 O Equity
        i1 I Sales
        e1 E Rent
      CHART
    end

    describe '#similar_codes' do
      let(:chart) { described_class.from_file(File.join(__dir__, 'samples', 'chart_of_accounts.txt')) }

      it 'returns the codes resembling the passed code, or an empty array if there are none' do
        expect(chart.similar_codes('supplis')).to eq(['supplies'])
        expect(chart.similar_codes('zzzzz')).to eq([])
        expect(chart.similar_codes('')).to eq([])
      end

      it 'returns an empty array when DidYouMean is not loaded' do
        hide_const('DidYouMean')
        expect(chart.similar_codes('supplis')).to eq([])
      end
    end
  end
end
