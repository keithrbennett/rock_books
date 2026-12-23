# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/cmd_line/receipts_command'

RSpec.describe RockBooks::ReceiptsCommand do
  let(:data) do
    {
      missing:  [{ receipt: 'missing.pdf', journal: 'general' }],
      unused:   ['unused.pdf'],
      existing: [{ receipt: 'existing.pdf', journal: 'general' }],
    }
  end

  before do
    allow(RockBooks::ReceiptsReportData).to receive(:new)
      .with(all_entries: [], receipt_dir: '/receipts')
      .and_return(instance_double(RockBooks::ReceiptsReportData, fetch: data))
  end

  def command(interactive_mode:)
    described_class.new(receipt_dir: '/receipts', interactive_mode: interactive_mode)
  end

  it 'returns the requested data without printing it in interactive mode' do
    interactive = command(interactive_mode: true)
    expect do
      expect(interactive.call('a') { [] }).to eq(data)
      expect(interactive.call('a') { [] }.keys).to eq(data.keys)
      expect(interactive.call('m') { [] }).to eq(data[:missing])
      expect(interactive.call('e') { [] }).to eq(data[:existing])
      expect(interactive.call('u') { [] }).to eq(data[:unused])
      expect(interactive.call('x') { [] }).to eq(data.slice(:missing, :unused))
      expect(interactive.call(:m) { [] }).to eq(data[:missing])
    end.not_to output.to_stdout
  end

  {
    'a' => %w[Missing Existing Unused],
    'm' => %w[Missing],
    'e' => %w[Existing],
    'u' => %w[Unused],
    'x' => %w[Missing Unused],
  }.each do |option, headings|
    it "prints only the lists selected by '#{option}', in order, in non-interactive mode" do
      printed_headings = satisfy { |text| text.scan(/^(\w+) Receipts:$/).flatten == headings }
      listed_files = satisfy do |text|
        text.scan(/(\w+)\.pdf/).flatten == headings.map(&:downcase)
      end
      expect { command(interactive_mode: false).call(option) { [] } }
        .to output(printed_headings.and(listed_files)).to_stdout
    end
  end

  [nil, 'z'].each do |option|
    it "rejects the option #{option.inspect} before getting any data, raising only in non-interactive mode" do
      expected = described_class::INVALID_OPTION_MESSAGE
      get_entries = -> { raise 'The entries should not be requested.' }
      expect(RockBooks::ReceiptsReportData).not_to receive(:new)

      expect { command(interactive_mode: false).call(option, &get_entries) }
        .to raise_error(RockBooks::Error, expected)
      expect { command(interactive_mode: true).call(option, &get_entries) }
        .to output("#{expected}\n").to_stdout
    end
  end

  it 'lists each valid receipt option on its own line in the invalid option message' do
    expect(described_class::INVALID_OPTION_MESSAGE.lines.map(&:chomp)).to eq([
      'Invalid option for receipts. Must be one of:',
      "  'a' - all",
      "  'm' - missing",
      "  'e' - existing",
      "  'u' - unused",
      "  'x' - errors (missing/unused)",
    ])
  end
end
