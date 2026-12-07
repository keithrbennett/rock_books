# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require_relative '../../../../../lib/rock_books/reports/helpers/markdown_file_finder'

RSpec.describe RockBooks::MarkdownFileFinder do
  describe '.find' do
    it 'returns an empty array when input_dir is nil or missing' do
      expect(described_class.find(nil)).to eq([])
      expect(described_class.find('/nonexistent/path/for/rock_books')).to eq([])
    end

    it 'finds markdown files recursively sorted by relative path and excludes hidden/system/nested-output dirs' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'z_notes.md'), '# Z')
        File.write(File.join(dir, 'a_readme.md'), '# A')
        File.write(File.join(dir, 'journal.txt'), 'not markdown')

        FileUtils.mkdir_p(File.join(dir, 'worksheets', 'q1'))
        File.write(File.join(dir, 'worksheets', 'q1', 'budget.md'), '# Budget')

        # Excluded directories
        FileUtils.mkdir_p(File.join(dir, '.hidden'))
        File.write(File.join(dir, '.hidden', 'secret.md'), '# Hidden')

        FileUtils.mkdir_p(File.join(dir, 'rockbooks-reports', 'txt'))
        File.write(File.join(dir, 'rockbooks-reports', 'txt', 'copied.md'), '# Copied')

        custom_out = File.join(dir, 'custom-out')
        FileUtils.mkdir_p(custom_out)
        File.write(File.join(custom_out, 'generated.md'), '# Generated')

        found = described_class.find(dir, output_dir: custom_out)

        expect(found.map(&:relative_path)).to eq([
          'a_readme.md',
          'worksheets/q1/budget.md',
          'z_notes.md',
        ])

        nested = found[1]
        expect(nested.relative_dir).to eq('worksheets/q1')
        expect(nested.basename).to eq('budget')
      end
    end

    it 'does not exclude files when output_dir equals or is an ancestor of input_dir' do
      Dir.mktmpdir do |dir|
        docs = File.join(dir, 'docs')
        FileUtils.mkdir_p(docs)
        File.write(File.join(docs, 'guide.md'), '# Guide')

        expect(described_class.find(docs, output_dir: docs).map(&:relative_path)).to eq(['guide.md'])
        expect(described_class.find(docs, output_dir: dir).map(&:relative_path)).to eq(['guide.md'])
      end
    end

    it 'handles directories whose names contain glob metacharacters and includes vendor/ folders' do
      Dir.mktmpdir do |dir|
        tricky = File.join(dir, 'notes [2026]')
        vendor = File.join(tricky, 'vendor')
        FileUtils.mkdir_p(vendor)
        File.write(File.join(tricky, 'item.md'), '# Item')
        File.write(File.join(vendor, 'acme.md'), '# Acme')

        found = described_class.find(tricky)
        expect(found.map(&:relative_path)).to eq(['item.md', 'vendor/acme.md'])
      end
    end
  end
end
