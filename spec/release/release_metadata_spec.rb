# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../scripts/release/release_metadata'

RSpec.describe RockBooks::Release::ReleaseMetadata do
  it 'can read the real version, release notes, and README' do
    root = described_class::ROOT
    version = described_class.version_from(root.join(described_class::VERSION_FILE).read)
    notes = root.join(described_class::NOTES_FILE).read(encoding: 'UTF-8')

    expect(version).to eq(RockBooks::VERSION)
    expect(described_class.latest_released_version(notes)).to be >= Gem::Version.new('0.12.0')
    expect(described_class.unreleased_headings(notes).size).to be <= 1
    expect(root.join('README.md').read(encoding: 'UTF-8').scan(described_class::README_VERSION))
      .to eq([version])
  end

  describe '.valid_version?' do
    %w[0.14.0 10.20.30 0.14.0.pre.1 0.14.0.rc.1].each do |version|
      it("accepts #{version}") { expect(described_class.valid_version?(version)).to be(true) }
    end

    ['0.14.0+build.1', '0.14.0-rc.1', '0.14', '0.14.0.', 'v0.14.0', ''].each do |version|
      it("rejects #{version.inspect}") { expect(described_class.valid_version?(version)).to be(false) }
    end
  end

  describe '.version_from' do
    it 'returns nil unless there is exactly one VERSION assignment' do
      one = "  VERSION = '0.14.0'\n"
      expect(['', one, one * 2].map { |source| described_class.version_from(source) })
        .to eq([nil, '0.14.0', nil])
    end
  end

  describe '.release_heading?' do
    {
      "### v0.14.0\n"                                 => false,
      "### v0.14.0 (2026-12-13)\r\n"                  => true,
      "### v0.14.0 (Unreleased)\n"                    => false,
      "### v0.14.0 (unreleased) \r\n"                 => false,
      "### v0.14.0.pre.1 (2026-12-13)\n"              => false,
      "## v0.14.0 (2026-12-13)\n"                     => false,
      "<!--\n### v0.14.0 (2026-12-13)\n-->\n"         => false,
      "```\n### v0.14.0 (2026-12-13)\n```\n"          => false,
      "```\nx\n`````\n\n### v0.14.0 (2026-12-13)\n"   => true,
      "- Handle `<!--`\n\n### v0.14.0 (2026-12-13)\n" => true,
    }.each do |notes, expected|
      it "returns #{expected} for #{notes.inspect}" do
        expect(described_class.release_heading?(notes, '0.14.0')).to be(expected)
      end
    end
  end

  describe '.release_section_content?' do
    {
      ''                              => false,
      "#### Breaking\n"               => false,
      "<!--\n* TODO\n-->\n"           => false,
      "*\n- [ ]\n1.\n"                => false,
      "---\n"                         => false,
      "```\n\n```\n"                  => false,
      "* A change\n"                  => true,
      "#### Breaking\n\n* A change\n" => true,
      "```\n### not a heading\n```\n" => true,
    }.each do |body, expected|
      it "returns #{expected} for a section with #{body.inspect}" do
        notes = "### v0.14.0 (2026-12-13)\n\n#{body}\n### v0.13.0\n\n* Old\n"
        expect(described_class.release_section_content?(notes, '0.14.0')).to be(expected)
      end
    end
  end

  describe '.latest_released_version' do
    it 'ignores unreleased headings, and ones in comments and code' do
      notes = "### v0.15.0 (Unreleased)\n\n<!--\n### v9.0.0\n-->\n```\n### v8.0.0\n```\n" \
              "### v0.9.0\n### v0.14.0 (2026-12-13)\n### v0.1.4, v0.1.5\n"
      expect(described_class.latest_released_version(notes)).to eq(Gem::Version.new('0.14.0'))
    end

    it 'returns nil when there are none' do
      expect(described_class.latest_released_version("### v0.15.0 (Unreleased)\n")).to be_nil
    end
  end
end
