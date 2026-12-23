# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'ostruct'
require 'pathname'
require 'stringio'
require 'tmpdir'
require 'yaml'
require_relative '../../../../lib/rock_books/cmd_line/data_exporter'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'
require_relative '../../../../lib/rock_books/serialization/data_loader'

RSpec.describe RockBooks::DataExporter do
  let(:sample_input_dir) do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_book_set) { RockBooks::BookSetLoader.load(sample_input_dir) }

  def build_exporter(book_set = sample_book_set, run_options: nil, stdout: StringIO.new,
    interactive_mode: false)
    described_class.new(
      book_set,
      run_options:      run_options,
      stdout:           stdout,
      interactive_mode: interactive_mode
    )
  end

  describe 'default destinations under ./rockbooks-exports/' do
    it 'writes json, yaml, and txt exports to default locations when DESTINATION is omitted' do
      Dir.mktmpdir do |work_dir|
        Dir.chdir(work_dir) do
          out = StringIO.new
          opts = OpenStruct.new(input_dir: sample_input_dir)
          exporter = build_exporter(run_options: opts, stdout: out)

          expect(exporter.call('json')).to be_nil
          json_path = File.join(RockBooks::DEFAULT_EXPORT_DIR, 'json', 'documents.json')
          expect(out.string).to include("Wrote #{json_path}\n")
          expect(RockBooks::Serialization::DataLoader.from_file(json_path)).to eq(sample_book_set)

          data_opts = OpenStruct.new(input_dir: sample_input_dir, export_content: 'data')
          data_out = StringIO.new
          build_exporter(run_options: data_opts, stdout: data_out).call('YAML')
          yaml_path = File.join(RockBooks::DEFAULT_EXPORT_DIR, 'yaml', 'data.yaml')
          expect(data_out.string).to include("Wrote #{yaml_path}\n")
          expect(YAML.safe_load_file(yaml_path)['content']).to eq('data')

          txt_out = StringIO.new
          build_exporter(run_options: opts, stdout: txt_out).call('txt')
          txt_dir = File.join(RockBooks::DEFAULT_EXPORT_DIR, 'txt')
          expect(txt_out.string).to include("Wrote 4 file(s) to #{txt_dir}\n")
          expect(RockBooks::BookSetLoader.load(txt_dir)).to eq(sample_book_set)
        end
      end
    end
  end

  describe 'explicit destinations and stdout (-)' do
    it 'writes explicit json/yaml/txt targets, respecting interactive_mode return values' do
      Dir.mktmpdir do |dir|
        json_dest = File.join(dir, 'nested', 'books.json')
        cli_out = StringIO.new
        expect(build_exporter(stdout: cli_out).call('json', json_dest, content: 'data')).to be_nil
        expect(cli_out.string).to eq("Wrote #{json_dest}\n")
        expect(JSON.parse(File.read(json_dest))['content']).to eq('data')

        shell_out = StringIO.new
        yaml_dest = File.join(dir, 'shell', 'books.yaml')
        result = build_exporter(stdout: shell_out, interactive_mode: true)
          .call(:yaml, yaml_dest, content: :documents)
        expect(result).to eq(yaml_dest)
        expect(shell_out.string).to be_empty
        expect(RockBooks::Serialization::DataLoader.from_file(yaml_dest)).to eq(sample_book_set)

        # txt export with default_spacing on a data-loaded BookSet (no TextBlocks).
        data_book_set = RockBooks::Serialization::DataLoader.from_file(json_dest)
        txt_dest = File.join(dir, 'spaced-txt')
        txt_paths = build_exporter(data_book_set, stdout: shell_out, interactive_mode: true)
          .call(:txt, txt_dest, default_spacing: true)
        expect(txt_paths.size).to eq(4)
        expect(shell_out.string).to be_empty
        chart_text = File.read(File.join(txt_dest, 'chart-of-accounts.txt'))
        expect(chart_text).to include("\n\n")
        expect(RockBooks::BookSetLoader.load(txt_dest).chart_of_accounts.accounts)
          .to eq(sample_book_set.chart_of_accounts.accounts)
      end
    end

    it "writes canonical JSON and YAML to stdout for '-', creates no directories, and returns nil" do
      Dir.mktmpdir do |work_dir|
        Dir.chdir(work_dir) do
          json_out = StringIO.new
          expect(build_exporter(stdout: json_out, interactive_mode: true).call(:json, '-')).to be_nil
          expect(json_out.string).to eq(sample_book_set.to_json(content: 'documents'))
          expect(Dir.exist?(RockBooks::DEFAULT_EXPORT_DIR)).to be false

          yaml_out = StringIO.new
          expect(build_exporter(stdout: yaml_out).call('yaml', '-', content: 'data')).to be_nil
          expect(yaml_out.string).to eq(sample_book_set.to_yaml(content: 'data'))
          expect(Dir.exist?(RockBooks::DEFAULT_EXPORT_DIR)).to be false
        end
      end
    end
  end

  describe 'argument and option validation' do
    it 'validates arguments before invoking the lazy book_set loader block' do
      loaded = false
      loader = -> do
        loaded = true
        sample_book_set
      end
      exporter = described_class.new(run_options: OpenStruct.new)

      expect { exporter.call(&loader) }
        .to raise_error(RockBooks::FormatError, /Missing export format/)
      expect { exporter.call('yml', &loader) }
        .to raise_error(RockBooks::FormatError, /Unsupported export format "yml" \(use 'yaml', not 'yml'\)/)
      expect { exporter.call('xml', &loader) }
        .to raise_error(RockBooks::FormatError, /Unsupported export format "xml"/)
      expect { exporter.call(123, &loader) }
        .to raise_error(RockBooks::FormatError, /Unsupported export format 123/)
      expect { exporter.call('json', 'a.json', 'extra', &loader) }
        .to raise_error(RockBooks::Error, /Too many arguments/)
      expect { exporter.call('json', unknown: true, &loader) }
        .to raise_error(RockBooks::Error, /Unknown option\(s\) for export_data: unknown/)
      expect { exporter.call('json', '--bogus', &loader) }
        .to raise_error(RockBooks::Error, /must not start with '-'/)
      expect { exporter.call('json', '', &loader) }
        .to raise_error(RockBooks::Error, /must be a non-empty path/)
      expect { exporter.call('json', "bad\0.json", &loader) }
        .to raise_error(RockBooks::Error, /contains a null byte/)
      expect { exporter.call('txt', '-', &loader) }
        .to raise_error(RockBooks::Error, /Stdout destination '-' is not supported for 'txt'/)
      expect(loaded).to be false
    end

    it 'enforces strict option separation between structured (json/yaml) and txt exports' do
      exporter = build_exporter

      expect { exporter.call('txt', content: 'data') }
        .to raise_error(RockBooks::Error, /--content \/ content: is not valid for 'txt'/)
      expect { exporter.call('txt', content: 'documents') }
        .to raise_error(RockBooks::Error, /--content \/ content: is not valid for 'txt'/)
      expect { exporter.call('json', default_spacing: true) }
        .to raise_error(RockBooks::Error, /--default_spacing \/ default_spacing: is only valid for 'txt'/)
      expect { exporter.call('yaml', default_spacing: false) }
        .to raise_error(RockBooks::Error, /--default_spacing \/ default_spacing: is only valid for 'txt'/)
      expect { exporter.call('json', content: 'results') }
        .to raise_error(RockBooks::Error, /Invalid export content "results"/)
      expect { exporter.call('json', content: 42) }
        .to raise_error(RockBooks::Error, /Invalid export content 42/)
      expect { exporter.call('txt', default_spacing: 'yes') }
        .to raise_error(RockBooks::Error, /default_spacing: must be true or false/)

      # CLI options from run_options are also enforced strictly.
      cli_content_opts = OpenStruct.new(export_content: 'documents')
      expect { build_exporter(run_options: cli_content_opts).call('txt') }
        .to raise_error(RockBooks::Error, /--content \/ content: is not valid for 'txt'/)

      cli_spacing_opts = OpenStruct.new(default_spacing: false)
      expect { build_exporter(run_options: cli_spacing_opts).call('json', '-') }
        .to raise_error(RockBooks::Error, /--default_spacing \/ default_spacing: is only valid for 'txt'/)

      # In interactive shell mode, startup CLI flags apply only to their matching format
      # while explicit keyword overrides on a mismatched call are still rejected.
      Dir.mktmpdir do |dir|
        shell_opts = OpenStruct.new(
          input_dir:       sample_input_dir,
          export_content:  'data',
          default_spacing: true
        )
        shell_exporter = build_exporter(run_options: shell_opts, interactive_mode: true)

        json_path = File.join(dir, 'shell.json')
        expect(shell_exporter.call(:json, json_path)).to eq(json_path)
        expect(JSON.parse(File.read(json_path))['content']).to eq('data')

        txt_dir = File.join(dir, 'shell-txt')
        expect(shell_exporter.call(:txt, txt_dir).size).to eq(4)

        expect { shell_exporter.call(:txt, txt_dir, content: 'data') }
          .to raise_error(RockBooks::Error, /--content \/ content: is not valid for 'txt'/)
        expect { shell_exporter.call(:json, json_path, default_spacing: true) }
          .to raise_error(RockBooks::Error, /--default_spacing \/ default_spacing: is only valid for 'txt'/)
      end
    end

    it 'rejects a missing or non-BookSet value' do
      expect { described_class.new(nil).call('json', '-') }
        .to raise_error(RockBooks::Error, /Expected BookSet, got NilClass/)
    end
  end

  describe 'destination and overwrite guards' do
    it 'rejects invalid destination types and wraps write errors in RockBooks::Error' do
      Dir.mktmpdir do |dir|
        existing_dir = File.join(dir, 'subdir')
        Dir.mkdir(existing_dir)
        expect { build_exporter.call('json', existing_dir) }
          .to raise_error(RockBooks::Error, /is an existing directory/)

        existing_file = File.join(dir, 'regular.txt')
        File.write(existing_file, 'x')
        expect { build_exporter.call('txt', existing_file) }
          .to raise_error(RockBooks::Error, /is not a directory/)

        dangling_link = File.join(dir, 'dangling')
        File.symlink(File.join(dir, 'nonexistent'), dangling_link)
        expect { build_exporter.call('txt', dangling_link) }
          .to raise_error(RockBooks::Error, /is not a directory/)

        # Parent path is a regular file -> mkdir_p fails with SystemCallError wrapped in Error.
        expect { build_exporter.call('json', File.join(existing_file, 'out.json')) }
          .to raise_error(RockBooks::Error, /Cannot write export file/)

        # A member path in a txt export directory that is itself a directory fails before writing anything.
        blocked_txt_dir = File.join(dir, 'blocked-txt')
        journal_name = sample_book_set.journals.first.text_file_name
        FileUtils.mkdir_p(File.join(blocked_txt_dir, journal_name))
        expect { build_exporter.call('txt', blocked_txt_dir) }
          .to raise_error(RockBooks::Error, /target is an existing directory/)
        expect(File.exist?(File.join(blocked_txt_dir, sample_book_set.chart_of_accounts.text_file_name)))
          .to be false
      end
    end

    it 'expands leading ~ destinations consistently for both writes and overwrite guards' do
      Dir.mktmpdir do |dir|
        original_home = ENV['HOME'] # rubocop:disable Style/EnvHome
        begin
          ENV['HOME'] = dir
          out = StringIO.new
          expected_path = File.join(dir, 'exported.json')
          build_exporter(stdout: out).call('json', '~/exported.json')
          expect(File.exist?(expected_path)).to be true
          expect(out.string).to eq("Wrote #{expected_path}\n")

          # Overwrite guard catches ~/... pointing at the -i file.
          opts = OpenStruct.new(input_dir: expected_path)
          expect { build_exporter(run_options: opts).call('json', '~/exported.json') }
            .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

          # Unknown ~user raises RockBooks::Error rather than bare ArgumentError.
          expect { build_exporter.call('json', '~no_such_rockbooks_user_xyz/out.json') }
            .to raise_error(RockBooks::Error, /Invalid path/)
        ensure
          ENV['HOME'] = original_home
        end
      end
    end

    it 'refuses to overwrite the -i input file (directly, via Pathname, symlink, or hardlink)' do
      Dir.mktmpdir do |dir|
        input_json = File.join(dir, 'books.json')
        original = sample_book_set.to_json(content: 'documents')
        File.write(input_json, original)

        opts = OpenStruct.new(input_dir: input_json)
        expect { build_exporter(run_options: opts).call('json', input_json) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        pathname_opts = OpenStruct.new(input_dir: Pathname.new(input_json))
        expect { build_exporter(run_options: pathname_opts).call('json', Pathname.new(input_json)) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        symlink_dest = File.join(dir, 'link.json')
        File.symlink(input_json, symlink_dest)
        expect { build_exporter(run_options: opts).call('json', symlink_dest) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        hardlink_dest = File.join(dir, 'hard.json')
        File.link(input_json, hardlink_dest)
        expect { build_exporter(run_options: opts).call('json', hardlink_dest) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        expect(File.read(input_json)).to eq(original)
      end
    end

    it 'refuses to overwrite member files in a directory -i via direct path, .., symlink, or hardlink' do
      Dir.mktmpdir do |dir|
        input_copy = File.join(dir, 'inputs')
        FileUtils.cp_r(sample_input_dir, input_copy)
        chart_name = sample_book_set.chart_of_accounts.text_file_name
        chart_file = File.join(input_copy, chart_name)
        original_chart = File.read(chart_file)

        opts = OpenStruct.new(input_dir: input_copy)
        exporter = build_exporter(run_options: opts)

        # Direct path and `..` path into the input directory.
        expect { exporter.call('json', chart_file) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)
        expect { exporter.call('yaml', File.join(input_copy, '..', 'inputs', chart_name)) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        # Symlink and hardlink outside the input directory pointing to a member file.
        sym_file = File.join(dir, 'chart-sym.json')
        File.symlink(chart_file, sym_file)
        expect { exporter.call('json', sym_file) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        hard_file = File.join(dir, 'chart-hard.json')
        File.link(chart_file, hard_file)
        expect { exporter.call('json', hard_file) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        # `..` through a symlink pointing to a subdirectory of the input directory.
        sub = File.join(input_copy, 'sub')
        Dir.mkdir(sub)
        sub_link = File.join(dir, 'sub-link')
        File.symlink(sub, sub_link)
        expect { exporter.call('json', File.join(sub_link, '..', chart_name)) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        # Separate txt export directory containing a symlink or hardlink to a member file.
        txt_sym_dir = File.join(dir, 'txt-sym-out')
        Dir.mkdir(txt_sym_dir)
        File.symlink(chart_file, File.join(txt_sym_dir, chart_name))
        expect { exporter.call('txt', txt_sym_dir) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        txt_hard_dir = File.join(dir, 'txt-hard-out')
        Dir.mkdir(txt_hard_dir)
        File.link(chart_file, File.join(txt_hard_dir, chart_name))
        expect { exporter.call('txt', txt_hard_dir) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input file/)

        expect(File.read(chart_file)).to eq(original_chart)
      end
    end

    it 'refuses to overwrite the -i input directory (directly or via symlink) on txt export' do
      Dir.mktmpdir do |dir|
        input_copy = File.join(dir, 'inputs')
        FileUtils.cp_r(sample_input_dir, input_copy)
        symlink_dir = File.join(dir, 'inputs-link')
        File.symlink(input_copy, symlink_dir)

        opts = OpenStruct.new(input_dir: input_copy)
        expect { build_exporter(run_options: opts).call('txt', input_copy) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input directory/)
        expect { build_exporter(run_options: opts).call('txt', symlink_dir) }
          .to raise_error(RockBooks::Error, /Refusing to overwrite input directory/)
      end
    end
  end
end
