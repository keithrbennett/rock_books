# frozen_string_literal: true

require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_smoke_test'

RSpec.describe RockBooks::Release::ReleaseSmokeTest do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:gem_file) { File.join(tmp_dir, 'rock_books.gem') }

  after { FileUtils.remove_entry(tmp_dir) }

  # Builds the gem, without the files that match `without`.
  def build_gem(without: nil)
    root = RockBooks::Release::ReleaseMetadata::ROOT.to_s
    Dir.chdir(root) do
      spec = Gem::Specification.load('rock_books.gemspec').dup
      spec.files = spec.files.grep_v(without) if without
      Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) do
        Gem::Package.build(spec, true, false, gem_file)
      end
    end
  end

  def smoke_test(file = gem_file)
    capture_output(swallow_exit: true) { described_class.new(file).call }
  end

  # Needs no real gem. The checks pass, except those given a failure message.
  def stubbed_smoke_test(failures = {})
    File.write(gem_file, 'stands in for a gem; only its SHA256 is read')
    described_class.new(gem_file).tap do |script|
      allow(script).to receive_messages(
        gem_spec:                    Gem::Specification.new('rock_books', '1.0.0'),
        stage_dependencies:          nil,
        install:                     nil,
        check_docs:                  nil,
        check_help:                  nil,
        check_mkdown2pdf_version:    nil,
        check_sample_data:           nil,
        check_write_reports_default: nil,
        check_write_reports_all:     nil,
        check_mkdown2pdf:            nil,
        **failures
      )
    end
  end

  it 'passes for the gem built from this checkout', :packaging do
    build_gem
    _result, out, err = smoke_test
    expect(err).to be_empty
    expect(out).to include('Smoke test passed for rock_books.gem.')
    expect(out).not_to include('✗')
  end

  it 'fails if the gem lacks files that it needs', :packaging do
    build_gem(without: /\.erb\z|MANUAL/)
    result, out, err = smoke_test
    expect(result).to be_a(SystemExit)
    expect(out).to include('✗ the documentation is packaged: missing or empty: MANUAL.md',
      '✗ rock_books write_reports writes HTML by default',
      '✗ rock_books -f html,pdf,txt write_reports writes all formats')
    expect(err).to match(/ERROR: \d smoke test check\(s\) failed/)
  end

  it 'stages the dependencies, installs the gem, and passes if every check does' do
    script = stubbed_smoke_test
    expect(script).to receive(:stage_dependencies).ordered
    expect(script).to receive(:install).ordered
    expect(script).to receive(:check_docs).ordered

    result, out, err = capture_output(swallow_exit: true) { script.call }
    expect(result).not_to be_a(SystemExit)
    expect(out).to end_with("Smoke test passed for rock_books.gem.\n")
    expect(out).not_to include('✗')
    expect(err).to be_empty
  end

  it 'runs every check, then aborts if any failed' do
    script = stubbed_smoke_test(check_docs: 'no docs', check_write_reports_default: 'no reports')
    result, out, err = capture_output(swallow_exit: true) { script.call }
    expect(result).to be_a(SystemExit)
    expect(out).to end_with(<<~TEXT)
      ✗ the documentation is packaged: no docs
      ✓ rock_books --help shows the version
      ✓ mkdown2pdf --version shows the version
      ✓ rock_books check accepts the sample data
      ✗ rock_books write_reports writes HTML by default: no reports
      ✓ rock_books -f html,pdf,txt write_reports writes all formats
      ✓ mkdown2pdf renders the manual
    TEXT
    expect(err).to include('ERROR: 2 smoke test check(s) failed for rock_books.gem')
  end

  it 'rejects missing and invalid gem files' do
    _result, _out, err = smoke_test
    expect(err).to include('is not a file')

    File.write(gem_file, 'not a gem')
    _result, _out, err = smoke_test
    expect(err).to include('is not a readable, valid gem')
  end

  it 'reports errors reading the gem file' do
    File.write(gem_file, '')
    [Errno::EACCES, Zlib::DataError].each do |error|
      allow(Gem::Package).to receive(:new).and_raise(error)
      _result, _out, err = smoke_test
      expect(err).to include('is not a readable, valid gem')
    end
  end

  it 'tests the gem in pkg/release by default, not the one that rake build writes' do
    root = Pathname.new(tmp_dir)
    stub_const('RockBooks::Release::ReleaseMetadata::ROOT', root)
    root.join('lib/rock_books').mkpath
    root.join('pkg').mkpath
    root.join('pkg/rock_books-0.14.0.gem').write('')
    version_file = root.join('lib/rock_books/version.rb')

    version_file.write("VERSION = '0.14.0'\n")
    _result, _out, err = smoke_test(nil)
    expect(err).to include('pkg/release/rock_books-0.14.0.gem not found')

    ['', "VERSION = 'abc'\n"].each do |source|
      version_file.write(source)
      _result, _out, err = smoke_test(nil)
      expect(err).to include('does not have exactly one valid VERSION')
    end
  end
end
