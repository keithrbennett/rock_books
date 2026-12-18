# frozen_string_literal: true

# spec/lib/rock_books/reports/data/receipts_report_data_spec.rb

require 'spec_helper'
require 'rock_books/reports/data/receipts_report_data'
require 'rock_books/documents/journal_entry'
require 'rock_books/types/entry_line'
require 'rock_books/types/expanded_entry'
require 'fileutils'
require 'tmpdir'
require 'date' # Added for Date.parse


RSpec.describe RockBooks::ReceiptsReportData do
  subject(:report_data) { described_class.new(all_entries: all_entries, receipt_dir: receipt_dir) }

  let(:all_entries) { [] }
  let(:receipt_dir) { Dir.mktmpdir }

  after do
    FileUtils.remove_entry(receipt_dir)
  end

  def create_receipt_file(relative_path)
    full_path = File.join(receipt_dir, relative_path)
    FileUtils.mkdir_p(File.dirname(full_path))
    FileUtils.touch(full_path)
    relative_path
  end

  def build_expanded_entry(date_string, doc_short_name, receipts_array)
    entry = RockBooks::JournalEntry.new(
      date:        Date.parse(date_string),
      total:       '10.00',
      lines:       [RockBooks::EntryLine.new(account_code: 'supplies', amount: '10.00')],
      description: 'description',
      receipts:    receipts_array
    )
    RockBooks::ExpandedEntry.new(entry: entry, doc_short_name: doc_short_name, acct_amounts: [])
  end

  def create_journal_entry(date_string, doc_short_name, receipts_array)
    all_entries << build_expanded_entry(date_string, doc_short_name, receipts_array)
  end

  context 'when handling existing_receipts' do
    let(:receipt_a) { create_receipt_file('01/2023-01-01-a.jpg') }
    let(:receipt_b) { create_receipt_file('01/2023-01-02-b.png') }
    let(:receipt_c) { create_receipt_file('02/2023-01-03-c.pdf') }

    before do
      create_journal_entry('2023-01-01', 'journal_x', [receipt_b, receipt_a])
      create_journal_entry('2023-01-02', 'journal_y', [receipt_a, receipt_c])
      create_journal_entry('2023-01-03', 'journal_x', [receipt_b]) # Duplicate receipt_b for journal_x
    end

    it 'sorts existing_receipts by receipt filespec then journal short name' do
      result = report_data.fetch
      expect(result[:existing]).to eq([
        { receipt: receipt_a, journal: 'journal_x' },
        { receipt: receipt_a, journal: 'journal_y' },
        { receipt: receipt_b, journal: 'journal_x' },
        { receipt: receipt_c, journal: 'journal_y' },
      ])
    end

    it 'removes duplicate existing_receipts (same receipt, same journal)' do
      # Add an entry that creates an identical existing_receipt hash
      create_journal_entry('2023-01-04', 'journal_x', [receipt_a])
      result = report_data.fetch
      expect(result[:existing].count { |r| r == { receipt: receipt_a, journal: 'journal_x' } }).to eq(1)
    end
  end

  context 'when handling missing_receipts' do
    let(:missing_receipt_d) { File.join('01', '2023-01-04-d.jpg') }
    let(:missing_receipt_e) { File.join('01', '2023-01-05-e.png') }
    let(:missing_receipt_f) { File.join('02', '2023-01-06-f.pdf') }

    before do
      create_journal_entry('2023-01-04', 'journal_p', [missing_receipt_e, missing_receipt_d])
      create_journal_entry('2023-01-05', 'journal_q', [missing_receipt_d, missing_receipt_f])
      # Duplicate missing_receipt_e for journal_p
      create_journal_entry('2023-01-06', 'journal_p', [missing_receipt_e])
    end

    it 'sorts missing_receipts by receipt filespec then journal short name' do
      result = report_data.fetch
      expect(result[:missing]).to eq([
        { receipt: missing_receipt_d, journal: 'journal_p' },
        { receipt: missing_receipt_d, journal: 'journal_q' },
        { receipt: missing_receipt_e, journal: 'journal_p' },
        { receipt: missing_receipt_f, journal: 'journal_q' },
      ])
    end

    it 'removes duplicate missing_receipts (same receipt, same journal)' do
      # Add an entry that creates an identical missing_receipt hash
      create_journal_entry('2023-01-07', 'journal_p', [missing_receipt_d])
      result = report_data.fetch
      expect(result[:missing].count do |r|
        r == { receipt: missing_receipt_d, journal: 'journal_p' }
      end).to eq(1)
    end
  end

  context 'when handling unused_receipt_filespecs' do
    let(:existing_on_disk_a) { create_receipt_file('01/alpha.jpg') }

    before do
      create_receipt_file('01/beta.png')
      create_receipt_file('02/gamma.pdf')
      # Reference '01/alpha.jpg' in a journal entry, leaving '01/beta.png' and '02/gamma.pdf' unused
      create_journal_entry('2023-02-01', 'journal_z', [existing_on_disk_a])
    end

    it 'sorts unused_receipt_filespecs alphabetically relative to receipt_dir' do
      result = report_data.fetch
      expect(result[:unused]).to eq([
        '01/beta.png',
        '02/gamma.pdf',
      ])
    end
  end

  context 'when receipt paths are absolute or escape receipt_dir' do
    it 'treats escaping paths as missing even if the target exists and handles glob metacharacters in root' do
      Dir.mktmpdir('rock_books_[test]') do |parent|
        secret = File.join(parent, 'secret.txt')
        File.write(secret, 'top secret')
        nested_receipt_dir = File.join(parent, 'receipts')
        FileUtils.mkdir_p(File.join(nested_receipt_dir, '01'))
        FileUtils.touch(File.join(nested_receipt_dir, '01', 'keep.pdf'))

        entries = [
          build_expanded_entry('2023-03-01', 'journal_z',
            ['../secret.txt', '/01/keep.pdf', '01/nonexistent/../keep.pdf', "01/nul\0.pdf"]),
        ]
        result = described_class.new(all_entries: entries, receipt_dir: nested_receipt_dir).fetch

        expect(result[:unused]).to eq(['01/keep.pdf'])
        expect(result[:existing]).to be_empty
        expect(result[:missing]).to eq([
          { receipt: '../secret.txt',              journal: 'journal_z' },
          { receipt: '/01/keep.pdf',               journal: 'journal_z' },
          { receipt: '01/nonexistent/../keep.pdf', journal: 'journal_z' },
          { receipt: "01/nul\0.pdf",               journal: 'journal_z' },
        ])
      end
    end

    it 'handles in-root symlinks cleanly and excludes symlinks escaping receipt_dir' do
      Dir.mktmpdir do |parent|
        outside = File.join(parent, 'outside.txt')
        File.write(outside, 'secret')
        nested_receipt_dir = File.join(parent, 'receipts')
        FileUtils.mkdir_p(File.join(nested_receipt_dir, '01'))
        target = File.join(nested_receipt_dir, '01', 'orig.pdf')
        FileUtils.touch(target)
        colon_file = File.join(nested_receipt_dir, 'a:1.pdf')
        FileUtils.touch(colon_file)
        File.symlink(target, File.join(nested_receipt_dir, 'latest.pdf'))
        File.symlink(outside, File.join(nested_receipt_dir, 'escape_link.pdf'))

        entries = [
          build_expanded_entry('2023-03-02', 'journal_z', ['latest.pdf', 'escape_link.pdf', 'a:1.pdf']),
        ]
        result = described_class.new(all_entries: entries, receipt_dir: nested_receipt_dir).fetch

        expect(result[:existing]).to eq([
          { receipt: 'a:1.pdf',    journal: 'journal_z' },
          { receipt: 'latest.pdf', journal: 'journal_z' },
        ])
        expect(result[:missing]).to eq([{ receipt: 'escape_link.pdf', journal: 'journal_z' }])
        expect(result[:unused]).to be_empty

        # Also verify backslash-separated path resolves cleanly to 01/orig.pdf
        bs_entries = [build_expanded_entry('2023-03-02', 'journal_z', ['01\orig.pdf'])]
        bs_result = described_class.new(all_entries: bs_entries, receipt_dir: nested_receipt_dir).fetch
        expect(bs_result[:existing]).to eq([{ receipt: '01\orig.pdf', journal: 'journal_z' }])
      end
    end

    it 'raises RockBooks::Error when receipt_dir is nil or empty and accepts empty Pathname dirs' do
      expect { described_class.new(all_entries: [], receipt_dir: nil).fetch }
        .to raise_error(RockBooks::Error, /Receipt directory is not configured/)

      Dir.mktmpdir do |empty_dir|
        data = described_class.new(all_entries: [], receipt_dir: Pathname.new(empty_dir)).fetch
        expect(data[:unused]).to eq([])
      end
    end
  end
end
