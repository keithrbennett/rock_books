# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tmpdir'
require 'ostruct'
require_relative '../../../../lib/rock_books/cmd_line/main'
require_relative '../../../../lib/rock_books/cmd_line/command_line_interface'

RSpec.describe RockBooks::CommandLineInterface do
  let(:sample_input_dir)   do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:sample_receipt_dir) { File.expand_path('../../../../sample_data/minimal/receipts', __dir__) }

  def build_options(output_dir:, input_dir: sample_input_dir, receipt_dir: sample_receipt_dir,
    do_receipts: true, interactive_mode: false, suppress_validation: false)
    OpenStruct.new(
      input_dir:                        input_dir,
      output_dir:                       output_dir,
      receipt_dir:                      receipt_dir,
      extra_output_line:                true,
      do_receipts:                      do_receipts,
      interactive_mode:                 interactive_mode,
      suppress_command_line_validation: suppress_validation
    )
  end

  describe 'validation and command lookup' do
    it 'raises RockBooks::Error when input_dir or receipt_dir does not exist' do
      Dir.mktmpdir do |out_dir|
        opts = build_options(output_dir: out_dir, input_dir: '/no/such/input',
          receipt_dir: '/no/such/receipts')
        expect do
          described_class.new(opts)
        end.to raise_error(RockBooks::Error, /Input directory.*does not exist/)
      end
    end

    it 'allows missing receipt_dir when do_receipts is false' do
      Dir.mktmpdir do |out_dir|
        opts = build_options(output_dir: out_dir, receipt_dir: '/no/such/receipts', do_receipts: false)
        opts.verbose_mode = true
        cli = described_class.new(opts)
        expect(cli.verbose_mode).to be true
        expect(described_class::BadCommandError < RockBooks::Error).to be true
      end
    end

    it 'does not create the output directory when validating options' do
      Dir.mktmpdir do |dir|
        out_dir = File.join(dir, 'reports')
        cli = described_class.new(build_options(output_dir: out_dir))
        expect { cli.cmd_c }.to output(/HSBC Checking/).to_stdout
        expect(File.exist?(out_dir)).to be false
      end
    end

    it 'resolves abbreviated and full command names via find_command_action' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir))
        expect(cli.find_command_action('w')).not_to be_nil
        expect(cli.find_command_action('write_reports')).not_to be_nil
        expect(cli.find_command_action('rec')).not_to be_nil
        expect(cli.find_command_action('jo')).not_to be_nil
        expect(cli.find_command_action('c')).not_to be_nil
        expect(cli.find_command_action('unknown_cmd')).to be_nil
        expect(cli.respond_to?(:write_reports)).to be true
        expect(cli.respond_to?(:rec)).to be true
        expect(cli.respond_to?(:unknown_cmd)).to be false
      end
    end
  end

  describe 'commands' do
    it 'executes chart, journals, help, project_page, td, receipts, and interactive reports' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir, interactive_mode: true))

        expect(cli.td('2020-05-01')).to eq(Date.iso8601('2020-05-01'))
        expect(cli.cmd_j).to contain_exactly('ck.hsbc.disb', 'general', 'hsbc_visa')
        expect { cli.cmd_c }.to output(/HSBC Checking/).to_stdout
        expect { cli.cmd_h }.to output(/Command Line Switches/).to_stdout
        expect { cli.cmd_proj }.to output(%r{https://github.com/keithrbennett/rock_books}).to_stdout

        rec_all = cli.cmd_rec(['a'])
        expect(rec_all).to include(:missing, :existing, :unused)
        expect(cli.cmd_rec(['m'])).to be_an(Array)
        expect(cli.cmd_rec(['e'])).to be_an(Array)
        expect(cli.cmd_rec(['u'])).to be_an(Array)
        expect(cli.cmd_rec(['x'])).to eq(missing: rec_all[:missing], unused: rec_all[:unused])

        rep = cli.cmd_rep
        expect(rep.keys).to include(:bs_is, :journals, :receipts)
        expect(rep.values.size).to eq(rep.keys.size)
        expect(rep.at(0)).not_to be_nil
      end
    end

    it 'checks the input files without writing reports, rereading them each time' do
      Dir.mktmpdir do |dir|
        input_dir = File.join(dir, 'inputs')
        output_dir = File.join(dir, 'reports')
        FileUtils.cp_r(sample_input_dir, input_dir)
        cli = described_class.new(build_options(output_dir: output_dir, input_dir: input_dir))
        check = cli.find_command_action('check')

        expect { check.() }.to output("No errors found in 3 journal(s) with 12 transaction(s).\n").to_stdout
        File.write(File.join(input_dir, 'bad.txt'), "@doc_type: journal\n@title: Bad\n")
        expect { check.() }.to raise_error(RockBooks::Error, /bad\.txt.*missing a required @short_name/)
        expect(File.exist?(output_dir)).to be false

        # The outdated book set is not used after a failed check.
        expect { cli.cmd_j }.to raise_error(RockBooks::Error, /bad\.txt/)

        expect(cli.find_command_action('che')).to equal(check)

        File.delete(File.join(input_dir, 'bad.txt'))
        # These abbreviations still mean chart_of_accounts.
        %w[c ch].each do |abbreviation|
          expect { cli.find_command_action(abbreviation).() }.to output(/HSBC Checking/).to_stdout
        end
      end
    end

    it 'requires the receipts directory for other commands but not for check' do
      original_argv = ARGV.dup
      options = build_options(output_dir: '/no/such/reports', receipt_dir: '/no/such/receipts')
      ARGV.replace(['check'])
      expect { described_class.new(options).call }.to output(/No errors found/).to_stdout
      ARGV.replace(['jo'])
      expect { described_class.new(options) }.to raise_error(RockBooks::Error, /Receipts directory/)
    ensure
      ARGV.replace(original_argv)
    end

    it 'raises on cmd_rep in non-interactive mode and cmd_rec when receipts disabled' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir, do_receipts: false,
          interactive_mode: false))

        expect { cli.cmd_rep }.to raise_error(RockBooks::Error, /only available in shell mode/)
        expect { cli.cmd_rec(['a']) }.to raise_error(RockBooks::Error, /disabled with --no-receipts/)
      end
    end

    it 'does not load the book set when the receipts option is invalid' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir))
        expect(RockBooks::BookSetLoader).not_to receive(:load)
        expect { cli.cmd_rec(['z']) }.to raise_error(RockBooks::Error, /Invalid option for receipts/)
      end
    end

    it 'dispatches CLI commands, handles unknown commands, reload, receipts, and post_process' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir, interactive_mode: false))

        expect { cli.cmd_rec(['a']) }.to output(/Missing Receipts/).to_stdout
        expect { cli.cmd_rec(['x']) }.to output(/Missing Receipts/).to_stdout
        expect { cli.cmd_rec(['z']) }.to raise_error(RockBooks::Error, /Invalid option for receipts/)
        expect { cli.quit }.to output(/only be run in shell mode/).to_stdout
        expect(cli.cmd_rel).to be_nil
        expect(cli.post_process('val')).to eq('val')
        expect(cli.enclose_in_hyphen_lines('hi')).to include('hi')
        expect { cli.not_a_real_command }.to output(/not a valid command/).to_stdout

        original_argv = ARGV.dup
        begin
          ARGV.replace(['proj'])
          expect { cli.call }.to output(%r{https://github.com/keithrbennett/rock_books}).to_stdout

          ARGV.replace([])
          expect { cli.process_command_line }.to output(/No operations specified/).to_stdout

          ARGV.replace(['bogus_cmd'])
          expect { suppress_output { cli.process_command_line } }.to raise_error(RockBooks::CommandLineInterface::BadCommandError)
          expect { cli.call }.to output(/Unrecognized command/).to_stdout
            .and raise_error(SystemExit) { |err| expect(err.status).to eq(-1) }
        ensure
          ARGV.replace(original_argv)
        end
      end
    end
  end

  describe RockBooks::Main do
    it 'checks directory option values for blankness without failing on invalid UTF-8 bytes' do
      invalid_utf8 = (+"\xFFreports").force_encoding(Encoding::UTF_8)
      expect(invalid_utf8.valid_encoding?).to be false
      result = nil
      main = described_class.new
      expect { result = main.expand_dir_option(invalid_utf8, 'output directory', '-o', '--output_dir') }
        .not_to raise_error
      expect(result.b).to end_with("/\xFFreports".b)
    end

    it "rejects blank and '='-prefixed directory option values" do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')
        expect_invalid = ->(args, message) do
          ARGV.replace([*args, 'w'])
          expect { described_class.new.parse_command_line }
            .to raise_error(OptionParser::InvalidArgument, message)
        end

        {
          %w[-i --input_dir]   => 'input',
          %w[-o --output_dir]  => 'output',
          %w[-r --receipt_dir] => 'receipt',
        }.each do |(short, long), name|
          # Blank values, in the separate-argument forms and the attached forms
          # (e.g. --output_dir="$UNSET" and -o="$UNSET"; OptionParser passes the latter as "=").
          ['', '   '].each do |blank|
            [[short, blank], [long, blank], ["#{long}=#{blank}"], ["#{short}=#{blank}"]].each do |args|
              expect_invalid.(args, /#{name} directory must not be blank/)
            end
          end

          # The short attached form passes "=DIR"; it is rejected, not created as "=DIR",
          # as is any value starting with '=' (the handler cannot tell the forms apart).
          # The message names the option's own forms and the ./=NAME workaround.
          forms = "use #{short} DIR, #{short}DIR, or #{long}=DIR"
          equals_message = %r{#{name} directory must not start with '='; #{forms} .*\./=NAME}
          [["#{short}=x"], ["#{long}==x"], [short, '=x'], [long, '=x']].each do |args|
            expect_invalid.(args, equals_message)
          end
        end

        # The ./=NAME workaround is accepted.
        ARGV.replace(['-o', './=x', 'c'])
        expect(described_class.new.parse_command_line.output_dir).to eq(File.expand_path('=x'))

        # Blank values from ROCKBOOKS_OPTIONS are rejected too.
        ENV['ROCKBOOKS_OPTIONS'] = '-o ""'
        ARGV.replace(['w'])
        expect { described_class.new.parse_command_line }
          .to raise_error(OptionParser::InvalidArgument, /output directory must not be blank/)
        ENV.delete('ROCKBOOKS_OPTIONS')

        # Like any invalid option, a blank one is rejected even when help is requested.
        ARGV.replace(['-h', '-o', ''])
        expect { described_class.new.parse_command_line }
          .to raise_error(OptionParser::InvalidArgument, /output directory must not be blank/)

        # Through Main#call: a clean message and a non-zero exit, with no backtrace.
        ARGV.replace(['--output_dir=', 'w'])
        expect do
          expect { described_class.new.call }.to raise_error(SystemExit) { |e| expect(e.status).not_to eq(0) }
        end.to output(
          a_string_matching(/\A-+\ninvalid argument: --output_dir= \(output directory must not be blank\)/)
            .and(satisfy { |s| !/\.rb:\d+/.match?(s) })
        ).to_stderr
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'parses command-line flags, ENV options, verbose output, and defaults cleanly' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV['ROCKBOOKS_OPTIONS'] = '-e false'
        ARGV.replace(['-i', sample_input_dir, '-o', sample_input_dir, '-r', sample_receipt_dir,
          '--no-receipts', '-s', '-v', '-h'])
        opts = nil
        expect { opts = described_class.new.parse_command_line }.to output(/Run Options:/).to_stdout

        expect(opts.input_dir).to eq(File.expand_path(sample_input_dir))
        expect(opts.output_dir).to eq(File.expand_path(sample_input_dir))
        expect(opts.receipt_dir).to eq(File.expand_path(sample_receipt_dir))
        expect(opts.extra_output_line).to be false
        expect(opts.do_receipts).to be false
        expect(opts.interactive_mode).to be true
        expect(opts.suppress_command_line_validation).to be true
        expect(ARGV).to include('h')

        ENV.delete('ROCKBOOKS_OPTIONS')
        ARGV.replace(['--extra_output_line', 'w'])
        long_opts = described_class.new.parse_command_line
        expect(long_opts.extra_output_line).to be true
        expect(ARGV).to eq(['w'])

        ARGV.replace(['--no-extra_output_line', 'w'])
        no_opts = described_class.new.parse_command_line
        expect(no_opts.extra_output_line).to be false
        expect(ARGV).to eq(['w'])
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'dispatches via Main#call with help flag when only switches are passed via CLI or ENV' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV['ROCKBOOKS_OPTIONS'] = '-e false'
        ARGV.replace([])
        expect { described_class.new.call }.to output(/Command Line Switches/).to_stdout

        ENV.delete('ROCKBOOKS_OPTIONS')
        ARGV.replace(['-e', 'false'])
        expect { described_class.new.call }.to output(/Command Line Switches/).to_stdout

        Dir.mktmpdir do |out_dir|
          ARGV.replace(['-i', '/no/such/dir', '-o', out_dir, 'c'])
          expect do
            expect { described_class.new.call }.to raise_error(SystemExit)
          end.to output(
            a_string_matching(/\A-+\nInput directory.*does not exist/m)
              .and(satisfy { |s| !/\.rb:\d+/.match?(s) })
          ).to_stderr
        end

        ARGV.replace(['--unknown-flag'])
        expect do
          expect { described_class.new.call }.to raise_error(SystemExit)
        end.to output(
          a_string_matching(/\A-+\ninvalid option: --unknown-flag/m)
            .and(satisfy { |s| !/\.rb:\d+/.match?(s) })
        ).to_stderr
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end
  end
end
