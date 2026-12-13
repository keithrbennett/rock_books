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

  it 'passes for the gem built from this checkout' do
    build_gem
    _result, out, err = smoke_test
    expect(err).to be_empty
    expect(out).to include('Smoke test passed for rock_books.gem.')
    expect(out).not_to include('✗')
  end

  it 'fails if the gem lacks files that it needs' do
    build_gem(without: /\.erb\z|MANUAL/)
    result, out, err = smoke_test
    expect(result).to be_a(SystemExit)
    expect(out).to include('✗ the documentation is packaged: missing or empty: MANUAL.md',
      '✗ rock_books write_reports writes reports')
    expect(err).to match(/ERROR: \d smoke test check\(s\) failed/)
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
