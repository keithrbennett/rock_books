# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../lib/rock_books/constants'

RSpec.describe RockBooks do
  describe '.to_decimal' do
    it 'returns a BigDecimal argument unchanged' do
      value = BigDecimal('12.345')
      expect(described_class.to_decimal(value)).to equal(value)
    end

    it 'converts Integers' do
      result = described_class.to_decimal(42)
      expect(result).to eq(BigDecimal('42'))
      expect(result).to be_a(BigDecimal)
    end

    it 'converts Floats via their shortest string representation, avoiding binary artifacts' do
      result = described_class.to_decimal(0.1)
      expect(result).to eq(BigDecimal('0.1'))
      expect(result).to be_a(BigDecimal)
    end

    it 'converts numeric Strings' do
      result = described_class.to_decimal('-1234.56')
      expect(result).to eq(BigDecimal('-1234.56'))
      expect(result).to be_a(BigDecimal)
    end

    it 'rejects non-numeric and hexadecimal Strings' do
      expect { described_class.to_decimal('abc') }.to raise_error(ArgumentError)
      expect { described_class.to_decimal('0x10') }.to raise_error(ArgumentError)
    end

    {
      'Float::NAN'            => Float::NAN,
      'Float::INFINITY'       => Float::INFINITY,
      '-Float::INFINITY'      => -Float::INFINITY,
      'BigDecimal::NAN'       => BigDecimal::NAN,
      'BigDecimal::INFINITY'  => BigDecimal::INFINITY,
      '-BigDecimal::INFINITY' => -BigDecimal::INFINITY,
    }.each do |label, value|
      it "rejects the non-finite value #{label}" do
        expect { described_class.to_decimal(value) }.to raise_error(ArgumentError, /finite/)
      end
    end

    [nil, true, Object.new, :sym, [1]].each do |value|
      it "rejects the unsupported type #{value.class}" do
        expect { described_class.to_decimal(value) }.to raise_error(ArgumentError, /Cannot convert/)
      end
    end
  end

  describe '.format_amount' do
    {
      BigDecimal('1234.5')                => '1234.50',
      BigDecimal('-0.10')                 => '-0.10',
      BigDecimal('0')                     => '0.00',
      42                                  => '42.00',
      '7.89'                              => '7.89',
      BigDecimal('0.125')                 => '0.125',
      BigDecimal('-0.004')                => '-0.004',
      BigDecimal('123456789012345678.91') => '123456789012345678.91',
    }.each do |value, expected|
      it "formats #{value.inspect} exactly as #{expected} without going through Float" do
        expect(described_class.format_amount(value)).to eq(expected)
      end
    end

    it 'rejects Floats, which may already carry binary artifacts' do
      expect { described_class.format_amount(0.1 + 0.2) }.to raise_error(ArgumentError, /Float/)
    end
  end

  describe '.data_file_path? and .canonical_path' do
    it 'recognizes existing .json, .yaml, and .yml regular files and resolves ancestor symlinks' do
      require 'pathname'
      require 'tmpdir'

      Dir.mktmpdir do |dir|
        json_file = File.join(dir, 'books.JSON')
        yml_file = File.join(dir, 'books.yml')
        txt_file = File.join(dir, 'notes.txt')
        json_dir = File.join(dir, 'dir.json')
        File.write(json_file, '{}')
        File.write(yml_file, '{}')
        File.write(txt_file, 'hi')
        Dir.mkdir(json_dir)

        expect(described_class.data_file_path?(json_file)).to be true
        expect(described_class.data_file_path?(Pathname.new(yml_file))).to be true
        expect(described_class.data_file_path?(txt_file)).to be false
        expect(described_class.data_file_path?(json_dir)).to be false
        expect(described_class.data_file_path?(File.join(dir, 'missing.json'))).to be false
        expect(described_class.data_file_path?("bad\0.json")).to be false
        expect(described_class.data_file_path?(nil)).to be false

        real_sub = File.join(dir, 'real')
        link_sub = File.join(dir, 'link')
        Dir.mkdir(real_sub)
        File.symlink(real_sub, link_sub)

        real_dir = File.realpath(real_sub)
        expect(described_class.canonical_path(File.join(link_sub, 'future', 'reports.json')))
          .to eq(File.join(real_dir, 'future', 'reports.json'))

        # `..` after a symlink resolves relative to the symlink target, not lexically.
        nested = File.join(real_sub, 'nested')
        Dir.mkdir(nested)
        nested_link = File.join(dir, 'nested_link')
        File.symlink(nested, nested_link)
        expect(described_class.canonical_path(File.join(nested_link, '..', 'sibling.json')))
          .to eq(File.join(real_dir, 'sibling.json'))
        expect(described_class.canonical_path(Pathname.new(File.join(nested_link, '..', 'future', 'a.json'))))
          .to eq(File.join(real_dir, 'future', 'a.json'))

        # Tilde expansion only expands the leading '~' segment, preserving symlink/.. semantics.
        original_home = ENV['HOME'] # rubocop:disable Style/EnvHome
        begin
          ENV['HOME'] = dir
          expect(described_class.canonical_path('~/nested_link/../sibling.json'))
            .to eq(File.join(real_dir, 'sibling.json'))
        ensure
          ENV['HOME'] = original_home
        end

        expect { described_class.expand_tilde_prefix('~no_such_rockbooks_user_xyz/out.json') }
          .to raise_error(RockBooks::Error, /Invalid path/)
      end
    end
  end

  describe 'loading without Bundler' do
    # Keeps the bundle's gem directories (e.g. vendor/bundle in CI) visible to the child process by default,
    # but without Bundler, so RubyGems itself must choose which bigdecimal to activate.
    def run_unbundled(script, gem_paths: Gem.path + [Gem.default_dir], gem_home: nil)
      require 'bundler'
      require 'open3'
      lib_dir = File.expand_path('../../../lib', __dir__)
      env = { 'GEM_PATH' => gem_paths.uniq.join(File::PATH_SEPARATOR) }
      env['GEM_HOME'] = gem_home if gem_home
      Bundler.with_unbundled_env do
        Open3.capture3(env, RbConfig.ruby, '-I', lib_dir, '-e', script)
      end
    end

    # Parses a journal and prints the parsed amount and the activated bigdecimal version,
    # optionally activating bigdecimal before loading RockBooks.
    def journal_parsing_script(preload_bigdecimal:)
      <<~RUBY
        #{"require 'bigdecimal'; preloaded_version = BigDecimal::VERSION" if preload_bigdecimal}
        require 'rock_books/documents/chart_of_accounts'
        require 'rock_books/documents/journal'
        #{"raise 'bigdecimal version changed' unless preloaded_version == BigDecimal::VERSION" if preload_bigdecimal}
        chart = RockBooks::ChartOfAccounts.from_string(
          "@doc_type: chart_of_accounts\\n@title: T\\n@entity: E\\n@start_date: 2018-01-01\\n@end_date: 2018-12-31\\n" \\
          "ck A Checking\\nsupplies E Supplies\\n")
        journal = RockBooks::Journal.from_string(chart,
          "@doc_type: journal\\n@title: J\\n@short_name: j\\n@account_code: ck\\n2018-05-01 12.34 supplies\\n")
        print journal.expanded_entries.first.acct_amounts.last.amount.to_s('F'), ' ', Gem.loaded_specs['bigdecimal'].version
      RUBY
    end

    it 'loads the library and prawn with the bigdecimal version the gemspec requires' do
      stdout, stderr, status = run_unbundled('require "rock_books"; require "prawn"; print BigDecimal::VERSION')
      expect(status).to be_success, stderr

      gemspec = Gem::Specification.load(File.expand_path('../../../rock_books.gemspec', __dir__))
      requirement = gemspec.runtime_dependencies.find { |dep| dep.name == 'bigdecimal' }.requirement
      expect(requirement).to be_satisfied_by(Gem::Version.new(stdout)), "loaded bigdecimal #{stdout}"
    end

    it 'loads journal parsing alongside an already activated bigdecimal of any version' do
      stdout, stderr, status = run_unbundled(journal_parsing_script(preload_bigdecimal: true))
      expect(status).to be_success, stderr
      expect(stdout.split.first).to eq('12.34')
    end

    it "loads journal parsing with only Ruby's default gems (e.g. only bigdecimal 4.x on Ruby 4.0)" do
      default_gems_only = { gem_paths: [Gem.default_dir], gem_home: Gem.default_dir }
      stdout, stderr, status = run_unbundled(journal_parsing_script(preload_bigdecimal: false),
        **default_gems_only)
      expect(status).to be_success, stderr

      # Ask a child process with the same environment which versions it can see, since where default gem
      # specifications live varies by installation (e.g. Debian keeps them outside Gem.default_dir).
      versions_script = 'print Gem::Specification.find_all_by_name("bigdecimal").map(&:version).join(" ")'
      versions_stdout, versions_stderr, versions_status = run_unbundled(versions_script, **default_gems_only)
      expect(versions_status).to be_success, versions_stderr
      available = versions_stdout.split.map { |version| Gem::Version.new(version) }
      expect(available).not_to be_empty

      # The activation logic prefers ~> 3.1 and falls back to the newest version, e.g. 4.0.1 on Ruby 4.0,
      # which exercises the fallback. Asserting the expected version shows which path was taken.
      expected = available.select { |version| Gem::Requirement.new('~> 3.1').satisfied_by?(version) }.max ||
        available.max
      expect(stdout.split).to eq(['12.34', expected.to_s])
    end
  end
end
