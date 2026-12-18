# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Each file should require its own dependencies, so it works when required on its own.
# These run in a separate process, since the spec process has already loaded everything.
RSpec.describe 'requiring individual files on their own' do
  scripts = {
    'rock_books/types/acct_amount'       => 'RockBooks::AcctAmount.new(date, "ck", "1.5")',
    'rock_books/documents/journal_entry' =>
      'RockBooks::JournalEntry.new(date: date, total: "1.50", ' \
      'lines: [RockBooks::EntryLine.new(account_code: "ck", amount: "1.50")])',
  }

  scripts.each do |path, constructor|
    it "#{path} serializes to JSON" do
      lib_dir = File.expand_path('../../../lib', __dir__)
      script = "date = Date.new(2018, 5, 1); print #{constructor}.to_json"
      command = [RbConfig.ruby, '-I', lib_dir, '-rdate', '-r', path, '-e', script]
      stdout, stderr, status = Open3.capture3(*command)
      expect(status).to be_success, stderr
      expect(JSON.parse(stdout)['date']).to eq('2018-05-01')
    end
  end

  it "requiring 'rock_books' loads BookSetLoader and BookSetReporter" do
    lib_dir = File.expand_path('../../../lib', __dir__)
    script = 'print [RockBooks.const_defined?(:BookSetLoader), RockBooks.const_defined?(:BookSetReporter)]'
    command = [RbConfig.ruby, '-I', lib_dir, '-r', 'rock_books', '-e', script]
    stdout, stderr, status = Open3.capture3(*command)
    expect(status).to be_success, stderr
    expect(stdout).to eq('[true, true]')
  end
end
