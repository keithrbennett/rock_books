# frozen_string_literal: true

require 'tmpdir'
require_relative '../../../spec_helper'
require_relative '../../../../lib/rock_books/text/chart_of_accounts_parser'

module RockBooks
  RSpec.describe Text::ChartOfAccountsParser do
    let(:sample_chart_path) do
      File.expand_path('../../../../sample_data/minimal/rockbooks-inputs/2018-xyz-chart-of-accounts.txt',
        __dir__)
    end

    it 'preserves section comments and blank lines as TextBlocks and sets text_file_name' do
      chart = described_class.parse_file(sample_chart_path)

      expect(chart).to be_frozen
      expect(chart.text_file_name).to eq('2018-xyz-chart-of-accounts.txt')
      expect(chart.items.first).to eq(TextBlock.new(text: "\n\n# Assets\n\n"))
      expect(chart.items.grep(TextBlock).map(&:text)).to eq([
        "\n\n# Assets\n\n",
        "\n\n# Liabilities\n\n",
        "\n\n# Equity\n\n",
        "\n\n# Income\n\n",
        "\n\n# Expenses\n\n",
      ])
      expect(chart.accounts.size).to eq(39)
    end

    it 'collects leading/header-adjacent comments at the start of items and preserves trailing blanks' do
      chart = described_class.parse_string(<<~CHART)
        # File header comment
        @doc_type: chart_of_accounts
        @title: T
        @entity: E
        @start_date: 2020-01-01
        @end_date: 2020-12-31

        ck asset Checking

        # trailing note

      CHART

      expect(chart.items.first).to eq(TextBlock.new(text: "# File header comment\n\n"))
      expect(chart.items[1]).to eq(Account.new('ck', :asset, 'Checking'))
      expect(chart.items[2]).to eq(TextBlock.new(text: "\n# trailing note\n\n"))
    end

    it 'rejects duplicate header directives and header directives after account lines' do
      dup_header = <<~CHART
        @doc_type: chart_of_accounts
        @title: First
        @title: Second
        @entity: E
        @start_date: 2020-01-01
        @end_date: 2020-12-31
        ck asset Checking
      CHART
      expect { described_class.parse_string(dup_header) }
        .to raise_error(Error, /Duplicate @title directive \(line 3\); first defined on line 2/)

      late_header = <<~CHART
        @doc_type: chart_of_accounts
        @title: First
        @entity: E
        @start_date: 2020-01-01
        ck asset Checking
        @end_date: 2020-12-31
      CHART
      expect { described_class.parse_string(late_header) }.to raise_error(Error) do |error|
        expect(error.errors.size).to eq(1)
        expect(error.message).to include('@end_date directive must appear before any accounts (line 6)')
      end

      # With an error collector, the late valid date is still retained in Lookup to bound journal checks.
      collector = ErrorCollector.new
      result = described_class.parse_string(late_header, error_collector: collector)
      expect(result.chart).to be_nil
      expect(result.lookup.end_date).to eq(Date.iso8601('2020-12-31'))
      expect(result.lookup.included_in_period?(Date.iso8601('2021-01-01'))).to be false

      # A late inverted date reports only the placement error (not a second period-order error).
      late_inverted = late_header.sub('2020-12-31', '2019-12-31')
      expect { described_class.parse_string(late_inverted) }.to raise_error(Error) do |error|
        expect(error.errors.size).to eq(1)
        expect(error.message).to include('@end_date directive must appear before any accounts (line 6)')
      end

      # An empty first @title followed by a valid @title reports only the duplicate error.
      empty_then_valid = dup_header.sub('@title: First', '@title:')
      expect { described_class.parse_string(empty_then_valid) }.to raise_error(Error) do |error|
        expect(error.errors.size).to eq(1)
        expect(error.message).to include('Duplicate @title directive (line 3); first defined on line 2')
      end

      # A malformed line before headers does not cascade into late-header errors.
      malformed_before_headers = "garbage\n#{dup_header.sub("@title: Second\n", '')}"
      expect { described_class.parse_string(malformed_before_headers) }.to raise_error(Error) do |error|
        expect(error.errors.size).to eq(1)
        expect(error.message).to include('Malformed account line')
      end
    end

    it 'defaults text_file_name to chart-of-accounts.txt when filespec is absent or non-.txt' do
      Dir.mktmpdir do |dir|
        non_txt = File.join(dir, 'chart.bak')
        File.write(non_txt, File.read(sample_chart_path))
        chart = described_class.parse_file(non_txt)
        expect(chart.text_file_name).to eq('chart-of-accounts.txt')
      end
    end
  end
end
