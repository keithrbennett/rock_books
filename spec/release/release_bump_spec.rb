# frozen_string_literal: true

require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_bump'

RSpec.describe RockBooks::Release::ReleaseBump do
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/rock_books/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }
  let(:files) { [version_file, notes_file] }
  let(:regenerate_commands) { [] }
  let(:regenerate_output) { "Regenerated sample reports\n" }
  let(:regenerate_success) { true }

  before do
    version_file.dirname.mkpath
    version_file.write("module RockBooks\n  VERSION = '0.13.0'\nend\n")
    notes_file.write("# Release Notes\n\n### v0.14.0 (Unreleased)\n\n* Café\n\n### v0.13.0\n\n* Old\n")
    allow(Open3).to receive(:capture3) do |*cmd|
      regenerate_commands << cmd
      status = instance_double(Process::Status, success?: regenerate_success)
      [regenerate_output, regenerate_success ? '' : 'regeneration failed', status]
    end
  end

  after { root.rmtree }

  def bump(version)
    capture_output(swallow_exit: true) do
      described_class.new(version, root: root, date: Date.new(2026, 12, 13)).call
    end
  end

  # Returns the error message after checking that no file changed.
  def rejected_bump(version)
    before = files.map(&:binread)
    result, _out, err = bump(version)
    expect(result).to be_a(SystemExit)
    expect(files.map(&:binread)).to eq(before)
    expect(regenerate_commands).to be_empty
    err
  end

  it 'updates the version, finalizes the release notes, and regenerates the sample reports' do
    _result, out, err = bump('0.14.0')

    expect(version_file.read).to eq("module RockBooks\n  VERSION = '0.14.0'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("# Release Notes\n\n### v0.14.0 (2026-12-13)\n\n* Café\n\n### v0.13.0\n\n* Old\n")
    expect(regenerate_commands).to eq([[RbConfig.ruby, root.join('bin/regenerate-sample-reports').to_s]])
    expect(out).to include('Regenerated sample reports', "git commit -m 'Release version 0.14.0'")
    expect(err).to be_empty
  end

  context 'when regenerating the sample reports fails' do
    let(:regenerate_success) { false }

    it 'aborts with the error' do
      result, _out, err = bump('0.14.0')
      expect(result).to be_a(SystemExit)
      expect(err).to include('regeneration failed')
    end
  end

  it 'accepts the current VERSION, as when it was already increased' do
    version_file.write("VERSION = '0.14.0'\n")
    bump('0.14.0')
    expect(notes_file.read).to include('### v0.14.0 (2026-12-13)')
  end

  it 'keeps the unreleased heading above a prerelease, then warns that the final release is empty' do
    bump('0.14.0.pre.1')
    expect(notes_file.read(encoding: 'UTF-8'))
      .to include("### v0.14.0 (Unreleased)\n\n### v0.14.0.pre.1 (2026-12-13)\n\n* Café\n")

    _result, _out, err = bump('0.14.0')
    expect(err).to include('WARNING: The RELEASE_NOTES.md section for v0.14.0 is empty')
  end

  it 'preserves CRLF line endings' do
    files.each { |file| file.binwrite(file.binread.gsub("\n", "\r\n")) }
    bump('0.14.0.pre.1')
    expect(notes_file.binread).to include("(Unreleased)\r\n\r\n### v0.14.0.pre.1 (2026-12-13)\r\n\r\n")
    expect(files.map(&:binread)).to all(satisfy { |text| text.count("\n") == text.scan("\r\n").size })
  end

  it 'ignores an unreleased heading in a comment' do
    comment = "<!-- é\n### v0.14.0 (Unreleased)\n-->\n"
    notes_file.write(comment + notes_file.read)
    bump('0.14.0')
    expect(notes_file.read(encoding: 'UTF-8')).to start_with("#{comment}# Release Notes\n\n### v0.14.0 (2026")
  end

  [nil, ''].each do |version|
    it("rejects #{version.inspect}") { expect(rejected_bump(version)).to include('Provide a version') }
  end

  it 'rejects an invalid version' do
    expect(rejected_bump('0.14.0-rc.1')).to include('Invalid release version: 0.14.0-rc.1')
  end

  it 'rejects a version older than the current one' do
    expect(rejected_bump('0.12.9')).to include('older than current VERSION 0.13.0')
  end

  it 'rejects a version that was already released' do
    expect(rejected_bump('0.13.0')).to include('must be newer than the latest release')
  end

  it 'rejects a version other than the one in the unreleased heading' do
    expect(rejected_bump('0.15.0')).to include('is for v0.14.0, not v0.15.0')
  end

  it 'rejects a prerelease named in the unreleased heading, which names the final version' do
    notes_file.write("### v0.14.0.pre.1 (Unreleased)\n\n* New\n")
    expect(rejected_bump('0.14.0.pre.1')).to include("Change the heading to '### v0.14.0 (Unreleased)'")
  end

  %w[lib/rock_books/version.rb RELEASE_NOTES.md].each do |path|
    it "can be run again after failing to write #{path}" do
      failing = described_class.new('0.14.0', root: root, date: Date.new(2026, 12, 13))
      allow(failing).to receive(:write).and_call_original
      allow(failing).to receive(:write).with(path, anything).and_raise(Errno::ENOSPC)
      expect { failing.call }.to raise_error(Errno::ENOSPC)

      result, _out, _err = bump('0.14.0')
      expect(result).not_to be_a(SystemExit)
      expect(version_file.read).to include('0.14.0')
      expect(notes_file.read).to include('### v0.14.0 (2026-12-13)')
    end
  end

  it 'rejects missing and duplicate unreleased headings' do
    heading = "### v0.14.0 (Unreleased)\n\n"
    ['', heading * 2].each do |notes|
      notes_file.write(notes)
      expect(rejected_bump('0.14.0')).to match(/Expected one .* found [02]\./)
    end
  end

  it 'rejects an unreadable current VERSION' do
    version_file.write("VERSION = '0.13'\n")
    expect(rejected_bump('0.14.0')).to include('does not have exactly one valid VERSION')
  end
end
