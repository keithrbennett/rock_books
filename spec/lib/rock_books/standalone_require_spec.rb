# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'yaml'

# Each file should require its own dependencies, so it works when required on its own.
# These run in a separate process, since the spec process has already loaded everything.
RSpec.describe 'requiring individual files on their own' do
  let(:lib_dir) { File.expand_path('../../../lib', __dir__) }

  it 'loads rock_books/types/acct_amount on its own' do
    script = 'date = Date.new(2018, 5, 1); ' \
      'aa = RockBooks::AcctAmount.new(date, "ck", "1.5"); ' \
      'print [aa.date.iso8601, aa.code, RockBooks.format_amount(aa.amount)].join("|")'
    command = [RbConfig.ruby, '-I', lib_dir, '-rdate', '-r', 'rock_books/types/acct_amount', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stdout).to eq('2018-05-01|ck|1.50')
  end

  it 'loads rock_books/documents/journal_entry on its own' do
    script = 'date = Date.new(2018, 5, 1); ' \
      'entry = RockBooks::JournalEntry.new(date: date, total: "1.50", ' \
      'lines: [RockBooks::EntryLine.new(account_code: "ck", amount: "1.50")]); ' \
      'print entry.to_h["date"], "|", entry.to_h["total"]'
    command = [RbConfig.ruby, '-I', lib_dir, '-r', 'rock_books/documents/journal_entry', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stdout).to eq('2018-05-01|1.50')
  end

  it 'loads rock_books/documents/book_set on its own and serializes to JSON and YAML' do
    script = <<~RUBY
      chart = RockBooks::ChartOfAccounts.new(
        doc_type: 'chart_of_accounts', title: 'T', entity: 'E',
        start_date: Date.iso8601('2018-01-01'), end_date: Date.iso8601('2018-12-31'),
        items: [RockBooks::Account.new(code: 'ck', type: :asset, name: 'Checking')]
      )
      journal = RockBooks::Journal.new(
        doc_type: 'journal', title: 'J', short_name: 'j',
        account_code: 'ck', debit_or_credit: :debit, items: []
      )
      bs = RockBooks::BookSet.new(chart_of_accounts: chart, journals: [journal])
      json_str = bs.to_json
      yaml_str = bs.to_yaml
      parsed_json = JSON.parse(json_str)
      parsed_yaml = YAML.safe_load(yaml_str)
      print [parsed_json == parsed_yaml, parsed_json['rockbooks_format_version']].join('|')
    RUBY
    command = [RbConfig.ruby, '-I', lib_dir, '-r', 'rock_books/documents/book_set', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stdout).to eq('true|1')
  end

  it 'loads rock_books/serialization/serializer on its own without circular require warnings' do
    script = 'print RockBooks::Serialization::Serializer::CONTENT_KINDS.join(",")'
    command = [RbConfig.ruby, '-w', '-I', lib_dir, '-r', 'rock_books/serialization/serializer', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stderr).not_to include('circular require')
    expect(stdout).to eq('documents,data')
  end

  it 'loads rock_books/serialization/data_loader on its own without circular require warnings' do
    script = 'print RockBooks::Serialization::DataLoader::TOP_LEVEL_KEYS.first'
    command = [RbConfig.ruby, '-w', '-I', lib_dir, '-r', 'rock_books/serialization/data_loader', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stderr).not_to include('circular require')
    expect(stdout).to eq('rockbooks_format_version')
  end

  it 'loads rock_books/serialization/results_serializer on its own without circular require warnings' do
    script = 'print RockBooks::Serialization::ResultsSerializer::CONTENT_KIND'
    command = [
      RbConfig.ruby, '-w', '-I', lib_dir, '-r', 'rock_books/serialization/results_serializer', '-e', script
    ]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stderr).not_to include('circular require')
    expect(stdout).to eq('results')
  end

  it 'loads rock_books/text/writer on its own without circular require warnings' do
    script = 'print RockBooks::Text::Writer.invalid_description_line_reason("123 Main St")'
    command = [RbConfig.ruby, '-w', '-I', lib_dir, '-r', 'rock_books/text/writer', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stderr).not_to include('circular require')
    expect(stdout).to eq('cannot start with a digit')
  end

  it "requiring 'rock_books' loads loader, reporter, serializers, data loader, and text writer" do
    script = 'print [RockBooks.const_defined?(:BookSetLoader), ' \
      'RockBooks.const_defined?(:BookSetReporter), ' \
      'RockBooks::Serialization.const_defined?(:Serializer), ' \
      'RockBooks::Serialization.const_defined?(:ResultsSerializer), ' \
      'RockBooks::Serialization.const_defined?(:DataLoader), ' \
      'RockBooks::Text.const_defined?(:Writer)]'
    command = [RbConfig.ruby, '-I', lib_dir, '-r', 'rock_books', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stdout).to eq('[true, true, true, true, true, true]')
  end
end
