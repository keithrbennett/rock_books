require 'spec_helper'
require 'stringio'
require 'tmpdir'
require 'fileutils'
require_relative '../../../../lib/rock_books/cmd_line/mkdown2pdf'

RSpec.describe RockBooks::Mkdown2Pdf do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }

  def run_cli(*args)
    described_class.run(args, stdout: stdout, stderr: stderr)
  end

  it 'renders PDF alongside input files by default' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'notes.md')
      File.write(md_path, "# Notes\n\nHello **world**.\n")

      code = run_cli(md_path)

      expect(code).to eq(0)
      pdf_path = File.join(dir, 'notes.pdf')
      expect(File.exist?(pdf_path)).to be true
      expect(File.binread(pdf_path).start_with?('%PDF-')).to be true
      expect(File.exist?(File.join(dir, 'notes.html'))).to be false
      expect(stdout.string).to include("Wrote: #{pdf_path}")
    end
  end

  it 'renders HTML only when --html is given, and both when --both is given' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'doc.md')
      File.write(md_path, "# Title\n\nBody text.\n")

      expect(run_cli('--html', md_path)).to eq(0)
      expect(File.exist?(File.join(dir, 'doc.html'))).to be true
      expect(File.exist?(File.join(dir, 'doc.pdf'))).to be false

      expect(run_cli('--both', md_path)).to eq(0)
      expect(File.exist?(File.join(dir, 'doc.pdf'))).to be true
      expect(stdout.string).to include('Skipped (up-to-date):')
    end
  end

  it 'recursively renders directories and mirrors structure into --output-dir' do
    Dir.mktmpdir do |dir|
      worksheets = File.join(dir, 'worksheets')
      nested = File.join(worksheets, 'q1')
      out_dir = File.join(dir, 'rendered')
      FileUtils.mkdir_p(nested)

      File.write(File.join(worksheets, 'summary.md'), "# Summary\n")
      File.write(File.join(nested, 'budget.md'), "# Q1 Budget\n")
      File.write(File.join(worksheets, 'sheet.csv'), "a,b\n1,2\n")

      code = run_cli('--both', '-o', out_dir, worksheets)

      expect(code).to eq(0)
      expect(File.exist?(File.join(out_dir, 'summary.pdf'))).to be true
      expect(File.exist?(File.join(out_dir, 'summary.html'))).to be true
      expect(File.exist?(File.join(out_dir, 'q1', 'budget.pdf'))).to be true
      expect(File.exist?(File.join(out_dir, 'q1', 'budget.html'))).to be true
      expect(File.exist?(File.join(out_dir, 'sheet.csv'))).to be false
    end
  end

  it 'works when --output-dir equals or is an ancestor of the input directory' do
    Dir.mktmpdir do |dir|
      docs = File.join(dir, 'docs')
      FileUtils.mkdir_p(docs)
      File.write(File.join(docs, 'guide.md'), "# Guide\n")

      expect(run_cli('-o', docs, docs)).to eq(0)
      expect(File.exist?(File.join(docs, 'guide.pdf'))).to be true

      expect(run_cli('-o', dir, docs)).to eq(0)
      expect(File.exist?(File.join(dir, 'guide.pdf'))).to be true
    end
  end

  it 'skips up-to-date outputs and re-renders when source is newer or --force is passed' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'plan.md')
      pdf_path = File.join(dir, 'plan.pdf')
      File.write(md_path, "# V1\n")

      expect(run_cli(md_path)).to eq(0)
      first_mtime = File.mtime(pdf_path)

      # Source older than output -> skipped
      File.utime(first_mtime - 10, first_mtime - 10, md_path)
      stdout.reopen('')
      expect(run_cli(md_path)).to eq(0)
      expect(stdout.string).to include("Skipped (up-to-date): #{pdf_path}")

      # Source newer than output -> re-rendered
      File.utime(first_mtime + 10, first_mtime + 10, md_path)
      stdout.reopen('')
      expect(run_cli(md_path)).to eq(0)
      expect(stdout.string).to include("Wrote: #{pdf_path}")

      # Forced re-render even when up-to-date
      stdout.reopen('')
      expect(run_cli('--force', md_path)).to eq(0)
      expect(stdout.string).to include("Wrote: #{pdf_path}")
    end
  end

  it 'errors on colliding output targets without writing files' do
    Dir.mktmpdir do |dir|
      dir_a = File.join(dir, 'a')
      dir_b = File.join(dir, 'b')
      out_dir = File.join(dir, 'out')
      FileUtils.mkdir_p([dir_a, dir_b])

      File.write(File.join(dir_a, 'notes.md'), "# A\n")
      File.write(File.join(dir_b, 'notes.md'), "# B\n")

      code = run_cli('-o', out_dir, dir_a, dir_b)

      expect(code).to eq(1)
      expect(stderr.string).to include('Output collision')
      expect(File.exist?(File.join(out_dir, 'notes.pdf'))).to be false
    end
  end

  it 'refuses to overwrite a source file even with --force or via symlink' do
    Dir.mktmpdir do |dir|
      pdf_source = File.join(dir, 'existing.pdf')
      File.write(pdf_source, 'ORIGINAL')

      code = run_cli('--force', pdf_source)

      expect(code).to eq(1)
      expect(stderr.string).to include('Refusing to overwrite source file')
      expect(File.read(pdf_source)).to eq('ORIGINAL')

      md_source = File.join(dir, 'notes.md')
      File.write(md_source, "# Notes\n")
      File.symlink(md_source, File.join(dir, 'notes.pdf'))

      stderr.reopen('')
      expect(run_cli('--force', md_source)).to eq(1)
      expect(stderr.string).to include('Refusing to overwrite source file')
      expect(File.read(md_source)).to eq("# Notes\n")
    end
  end

  it 'validates --output-dir against empty string and existing files' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'doc.md')
      existing_file = File.join(dir, 'not_a_dir')
      File.write(md_path, "# Doc\n")
      File.write(existing_file, 'data')

      expect(run_cli('-o', '', md_path)).to eq(1)
      expect(stderr.string).to include('Output directory cannot be empty')

      stderr.reopen('')
      expect(run_cli('-o', existing_file, md_path)).to eq(1)
      expect(stderr.string).to include('not a directory')
    end
  end

  it 'handles UTF-8 BOM, continues past per-file errors, and exits non-zero on failure' do
    Dir.mktmpdir do |dir|
      bad_md = File.join(dir, 'bad.md')
      good_md = File.join(dir, 'good.md')
      File.binwrite(bad_md, "\xFF\xFEinvalid utf8")
      File.binwrite(good_md, "\xEF\xBB\xBF# Good Heading\n")

      code = run_cli('--html', bad_md, good_md)

      expect(code).to eq(1)
      expect(stderr.string).to include("Error: #{bad_md}:")
      expect(File.exist?(File.join(dir, 'good.html'))).to be true
      expect(File.read(File.join(dir, 'good.html'))).to include('<h1')
    end
  end

  it 'does not treat a directory at the target path as up-to-date' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'report.md')
      File.write(md_path, "# Report\n")
      FileUtils.mkdir_p(File.join(dir, 'report.pdf'))

      code = run_cli(md_path)

      expect(code).to eq(1)
      expect(stderr.string).to include("Error: #{md_path}:")
      expect(stdout.string).not_to include('Skipped (up-to-date)')
    end
  end

  it 'suppresses progress output with --quiet' do
    Dir.mktmpdir do |dir|
      md_path = File.join(dir, 'quiet.md')
      File.write(md_path, "# Quiet\n")

      expect(run_cli('--quiet', md_path)).to eq(0)
      expect(stdout.string).to be_empty
    end
  end

  it 'returns non-zero exit code on missing path, invalid flag, or no arguments' do
    expect(run_cli).to eq(1)
    expect(stderr.string).to include('Please specify one or more Markdown files or directories')

    stderr.reopen('')
    expect(run_cli('/no/such/file.md')).to eq(1)
    expect(stderr.string).to include('Path not found')

    stderr.reopen('')
    expect(run_cli('--bogus-flag')).to eq(1)
    expect(stderr.string).to include('invalid option')
  end

  it 'prints help and version with exit code 0' do
    expect(run_cli('--help')).to eq(0)
    expect(stdout.string).to include('Usage: mkdown2pdf')

    stdout.reopen('')
    expect(run_cli('--version')).to eq(0)
    expect(stdout.string).to include('mkdown2pdf')
  end
end
