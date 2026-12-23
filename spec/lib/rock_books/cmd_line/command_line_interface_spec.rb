# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tempfile'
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
        end.to raise_error(RockBooks::Error, /Input path.*does not exist/)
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
        expect { cli.cmd_rec(['a']) }.to raise_error(RockBooks::Error, /disabled with --receipts false/)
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

          # No-arg CLI commands reject extra arguments via BadCommandError (stdout after help).
          [
            %w[w pdf],
            %w[write_reports pdf],
            %w[check foo],
            %w[che foo],
            %w[c bar],
            %w[jo baz],
            %w[proj x],
            %w[h x],
            %w[rel x],
            %w[rep foo],
            %w[q foo],
            %w[x foo],
          ].each do |cmd_args|
            ARGV.replace(cmd_args)
            expected = Regexp.new(
              "Command Line Switches.*Command '#{cmd_args.first}' takes no arguments; " \
              "got #{Regexp.escape(cmd_args[1..].inspect)}\\.",
              Regexp::MULTILINE
            )
            expect { cli.call }.to output(expected).to_stdout
              .and raise_error(SystemExit) { |err| expect(err.status).to eq(-1) }
          end

          # Commands that take arguments (receipts) still accept them.
          ARGV.replace(%w[rec a])
          expect { cli.call }.to output(/Missing Receipts/).to_stdout
        ensure
          ARGV.replace(original_argv)
        end
      end
    end

    it 'passes startup formats and shell w arguments to BookSetReporter without mutating startup selection' do
      Dir.mktmpdir do |out_dir|
        opts = build_options(output_dir: out_dir, interactive_mode: true)
        opts.output_formats = %i[txt]
        cli = described_class.new(opts)

        received_formats = []
        fake_reporter = instance_double(RockBooks::BookSetReporter, generate: nil)
        allow(RockBooks::BookSetReporter).to receive(:new) do |_book_set, **kwargs|
          received_formats << kwargs[:formats]
          fake_reporter
        end

        cli.w
        cli.w(:pdf)
        cli.w('pdf')
        cli.w(:pdf, :txt)
        cli.w(%i[pdf txt])
        cli.w('html,pdf')
        cli.w

        expect(received_formats).to eq([
          %i[txt],
          %i[pdf],
          %i[pdf],
          %i[pdf txt],
          %i[pdf txt],
          %i[html pdf],
          %i[txt],
        ])
      end
    end

    it 'handles invalid shell w arguments on stderr without loading book_set or exiting' do
      Dir.mktmpdir do |out_dir|
        cli = described_class.new(build_options(output_dir: out_dir, interactive_mode: true))
        expect(RockBooks::BookSetLoader).not_to receive(:load)

        [
          [nil],
          [[]],
          [''],
          [:clear],
          [:bogus],
          [123],
          [[:pdf, nil]],
          [[[:pdf]]],
        ].each do |bad_args|
          result = :not_nil
          expect { result = cli.w(*bad_args) }
            .to output(/Valid formats: html, pdf, txt, json, yaml\./i).to_stderr
          expect(result).to be_nil
        end
      end
    end

    it 'tolerates run_options without an output_formats member in cmd_w' do
      Dir.mktmpdir do |out_dir|
        struct_opts = Struct.new(
          :input_dir, :output_dir, :receipt_dir, :extra_output_line,
          :do_receipts, :interactive_mode, :verbose_mode, :suppress_command_line_validation
        ).new(sample_input_dir, out_dir, sample_receipt_dir, true, false, false, false, false)
        cli = described_class.new(struct_opts)

        fake_reporter = instance_double(RockBooks::BookSetReporter, generate: nil)
        allow(RockBooks::BookSetReporter).to receive(:new).and_return(fake_reporter)
        expect { cli.cmd_w }.to output(/Only html was written/).to_stderr
        expect(RockBooks::BookSetReporter)
          .to have_received(:new).with(anything, run_options: anything, formats: nil)
      end
    end

    describe 'default format hint' do
      def capture_stderr_with_tempfile
        old_err = $stderr
        Tempfile.create('rock_books-stderr') do |file|
          $stderr = file
          yield
          file.flush
          file.rewind
          file.read
        end
      ensure
        $stderr = old_err
      end

      it 'prints the CLI hint after generate completes on default runs, and omits it when explicit or nil' do
        Dir.mktmpdir do |out_dir|
          cli = described_class.new(build_options(output_dir: out_dir, do_receipts: false))
          err = capture_stderr_with_tempfile { cli.cmd_w }
          expect(File.exist?(File.join(out_dir, 'html', 'index.html'))).to be true
          expect(err).to eq("#{RockBooks::OutputFormats.default_hint(mode: :cli)}\n")

          # BookSetReporter itself prints no hint.
          reporter_opts = build_options(output_dir: out_dir, do_receipts: false)
          book_set = RockBooks::BookSetLoader.load(reporter_opts)
          reporter_err = capture_stderr_with_tempfile do
            RockBooks::BookSetReporter.new(book_set, run_options: reporter_opts).generate
          end
          expect(reporter_err).to be_empty

          # Explicit -f html or -f pdf prints no hint.
          %i[html pdf].each do |fmt|
            explicit_opts = build_options(output_dir: out_dir, do_receipts: false)
            explicit_opts.output_formats = [fmt]
            explicit_cli = described_class.new(explicit_opts)
            allow(RockBooks::BookSetReporter).to receive(:new)
              .and_return(instance_double(RockBooks::BookSetReporter, generate: nil))
            expect { explicit_cli.cmd_w }.not_to output.to_stderr
          end
        end
      end

      it 'prints nothing when OutputFormats.default_hint returns nil' do
        stub_const('RockBooks::OutputFormats::DEFAULT_NAMES', RockBooks::OutputFormats.names.freeze)
        Dir.mktmpdir do |out_dir|
          cli = described_class.new(build_options(output_dir: out_dir, do_receipts: false))
          allow(RockBooks::BookSetReporter).to receive(:new)
            .and_return(instance_double(RockBooks::BookSetReporter, generate: nil))
          expect { cli.cmd_w }.not_to output.to_stderr
        end
      end

      it 'shows the shell hint at most once per session, unaffected by explicit or failed w calls' do
        Dir.mktmpdir do |out_dir|
          cli = described_class.new(
            build_options(output_dir: out_dir, do_receipts: false, interactive_mode: true)
          )
          fake_reporter = instance_double(RockBooks::BookSetReporter)
          allow(RockBooks::BookSetReporter).to receive(:new).and_return(fake_reporter)

          # Explicit w :pdf shows no hint and does not consume the one-time hint.
          allow(fake_reporter).to receive(:generate)
          expect { cli.w(:pdf) }.not_to output.to_stderr

          # Failed plain w shows no hint and does not consume the one-time hint.
          allow(fake_reporter).to receive(:generate).and_raise(RockBooks::Error, 'disk full')
          expect do
            expect { cli.w }.to raise_error(RockBooks::Error, 'disk full')
          end.not_to output.to_stderr

          # First successful plain w prints the shell hint once.
          allow(fake_reporter).to receive(:generate)
          expect { cli.w }.to output("#{RockBooks::OutputFormats.default_hint(mode: :shell)}\n").to_stderr

          # Second plain w does not repeat it.
          expect { cli.w }.not_to output.to_stderr

          # Shell started with explicit -f html never shows the hint.
          explicit_opts = build_options(output_dir: out_dir, do_receipts: false, interactive_mode: true)
          explicit_opts.output_formats = %i[html]
          explicit_cli = described_class.new(explicit_opts)
          expect { explicit_cli.w }.not_to output.to_stderr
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
          %w[-i --input]       => ['input path', 'PATH'],
          %w[-o --output_dir]  => ['output directory', 'DIR'],
          %w[-r --receipt_dir] => ['receipt directory', 'DIR'],
        }.each do |(short, long), (description, placeholder)|
          # Blank values, in the separate-argument forms and the attached forms
          # (e.g. --output_dir="$UNSET" and -o="$UNSET"; OptionParser passes the latter as "=").
          ['', '   '].each do |blank|
            [[short, blank], [long, blank], ["#{long}=#{blank}"], ["#{short}=#{blank}"]].each do |args|
              expect_invalid.(args, /#{description} must not be blank/)
            end
          end

          # The short attached form passes "=DIR"; it is rejected, not created as "=DIR",
          # as is any value starting with '=' (the handler cannot tell the forms apart).
          # The message names the option's own forms and the ./=NAME workaround.
          forms = "use #{short} #{placeholder}, #{short}#{placeholder}, or #{long}=#{placeholder}"
          equals_message = %r{#{description} must not start with '='; #{forms} .*\./=NAME}
          [["#{short}=x"], ["#{long}==x"], [short, '=x'], [long, '=x']].each do |args|
            expect_invalid.(args, equals_message)
          end
        end

        # The old --input_dir long option has been renamed to --input.
        ARGV.replace(['--input_dir', sample_input_dir, 'check'])
        expect { described_class.new.parse_command_line }
          .to raise_error(OptionParser::InvalidOption, /--input_dir/)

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
          '--receipts', 'false', '-s', '-v', 'true', '-h'])
        opts = nil
        expect { opts = described_class.new.parse_command_line }.to output(/Run Options:/).to_stderr

        expect(opts.input_dir).to eq(File.expand_path(sample_input_dir))
        expect(opts.output_dir).to eq(File.expand_path(sample_input_dir))
        expect(opts.receipt_dir).to eq(File.expand_path(sample_receipt_dir))
        expect(opts.extra_output_line).to be false
        expect(opts.do_receipts).to be false
        expect(opts.interactive_mode).to be false
        expect(opts.suppress_command_line_validation).to be true
        expect(ARGV).to eq(['h'])

        ENV.delete('ROCKBOOKS_OPTIONS')
        ARGV.replace(['-s'])
        shell_opts = described_class.new.parse_command_line
        expect(shell_opts.interactive_mode).to be true

        ARGV.replace(%w[--extra_output_line true w])
        long_opts = described_class.new.parse_command_line
        expect(long_opts.extra_output_line).to be true
        expect(ARGV).to eq(['w'])

        ARGV.replace(%w[--extra_output_line=false w])
        no_opts = described_class.new.parse_command_line
        expect(no_opts.extra_output_line).to be false
        expect(ARGV).to eq(['w'])
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'requires explicit Boolean values for -e, -v, --default_spacing, and --receipts' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')

        # Defaults when omitted (default_spacing must remain nil).
        ARGV.replace(['w'])
        defaults = described_class.new.parse_command_line
        expect(defaults.extra_output_line).to be true
        expect(defaults.verbose_mode).to be_nil
        expect(defaults.default_spacing).to be_nil
        expect(defaults.do_receipts).to be true
        expect(ARGV).to eq(['w'])

        # Valid forms across all four options, covering all accepted TrueClass values.
        [
          [%w[-v true w],                  :verbose_mode,      true],
          [%w[-vfalse w],                  :verbose_mode,      false],
          [%w[--verbose=false w],          :verbose_mode,      false],
          [%w[--verbose + w],              :verbose_mode,      true],
          [%w[-e true -e false w],         :extra_output_line, false],
          [%w[-efalse w],                  :extra_output_line, false],
          [%w[--extra_output_line=true w], :extra_output_line, true],
          [%w[--extra_output_line - w],    :extra_output_line, false],
          [%w[--receipts no w],            :do_receipts,       false],
          [%w[--receipts=yes w],           :do_receipts,       true],
          [%w[--receipts n w],             :do_receipts,       false],
          [%w[--receipts y w],             :do_receipts,       true],
          [%w[--default_spacing t w],      :default_spacing,   true],
          [%w[--default_spacing=f w],      :default_spacing,   false],
        ].each do |args, attr, expected|
          ARGV.replace(args.dup)
          opts = nil
          suppress_output { opts = described_class.new.parse_command_line }
          expect(opts.public_send(attr)).to be(expected), "for #{args.inspect}"
          expect(ARGV).to eq(['w']), "for #{args.inspect}"
        end

        # ROCKBOOKS_OPTIONS values are overridden by later command-line values.
        ENV['ROCKBOOKS_OPTIONS'] = '-v true -e false --receipts false --default_spacing true'
        ARGV.replace(%w[-v false -e true --receipts yes --default_spacing false w])
        overridden = described_class.new.parse_command_line
        expect(overridden.verbose_mode).to be false
        expect(overridden.extra_output_line).to be true
        expect(overridden.do_receipts).to be true
        expect(overridden.default_spacing).to be false
        expect(ARGV).to eq(['w'])
        ENV.delete('ROCKBOOKS_OPTIONS')

        # Missing, invalid, combined, '='-short, and removed --no- forms.
        [
          [%w[-e w],                     OptionParser::InvalidArgument],
          [%w[--extra_output_line w],    OptionParser::InvalidArgument],
          [%w[-v w],                     OptionParser::InvalidArgument],
          [%w[--verbose w],              OptionParser::InvalidArgument],
          [%w[--default_spacing w],      OptionParser::InvalidArgument],
          [%w[--receipts w],             OptionParser::InvalidArgument],
          [['-e'],                       OptionParser::MissingArgument],
          [['--extra_output_line'],      OptionParser::MissingArgument],
          [['-v'],                       OptionParser::MissingArgument],
          [['--verbose'],                OptionParser::MissingArgument],
          [['--default_spacing'],        OptionParser::MissingArgument],
          [['--receipts'],               OptionParser::MissingArgument],
          [%w[-ev w],                    OptionParser::InvalidArgument],
          [%w[-ve w],                    OptionParser::InvalidArgument],
          [%w[-e=false w],               OptionParser::InvalidArgument],
          [%w[-v=false w],               OptionParser::InvalidArgument],
          [%w[--no-extra_output_line w], OptionParser::InvalidOption],
          [%w[--no-verbose w],           OptionParser::InvalidOption],
          [%w[--no-default_spacing w],   OptionParser::InvalidOption],
          [%w[--no-receipts w],          OptionParser::InvalidOption],
          [%w[-v -h],                    OptionParser::InvalidArgument],
          [%w[-h -v],                    OptionParser::MissingArgument],
          [%w[-h --no-receipts],         OptionParser::InvalidOption],
        ].each do |args, error_class|
          ARGV.replace(args.dup)
          expect { described_class.new.parse_command_line }
            .to raise_error(error_class), "for #{args.inspect}"
        end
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
            a_string_matching(/\A-+\nInput path.*does not exist/m)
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

    it 'parses -f/--format options additively with clear, ROCKBOOKS_OPTIONS, and strict validation' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')

        ARGV.replace(['w'])
        expect(described_class.new.parse_command_line.output_formats).to be_nil

        ARGV.replace(['-fhtml', 'w'])
        expect(described_class.new.parse_command_line.output_formats).to eq(%i[html])

        ARGV.replace(['--format=txt,pdf', 'w'])
        expect(described_class.new.parse_command_line.output_formats).to eq(%i[pdf txt])

        ARGV.replace(['-f', 'txt', '-f', 'html, pdf', 'w'])
        expect(described_class.new.parse_command_line.output_formats).to eq(%i[html pdf txt])

        ENV['ROCKBOOKS_OPTIONS'] = '--format pdf'
        ARGV.replace(['-f', 'html', 'w'])
        expect(described_class.new.parse_command_line.output_formats).to eq(%i[html pdf])

        ENV['ROCKBOOKS_OPTIONS'] = '--format html,pdf,txt'
        ARGV.replace(['-f', 'CLEAR,html', 'w'])
        expect(described_class.new.parse_command_line.output_formats).to eq(%i[html])

        ENV.delete('ROCKBOOKS_OPTIONS')
        ARGV.replace(['-f'])
        expect { described_class.new.parse_command_line }.to raise_error(OptionParser::MissingArgument)

        [
          ['-f', ''],
          ['--format='],
          ['-f', '   '],
          ['-f', 'html,,pdf'],
          ['-f', 'html,'],
          ['-f=html'],
          ['-f', 'bogus,clear,html'],
          ['-f', 'html pdf'],
          ['-f', 'clear'],
          ['-f', 'html,clear'],
        ].each do |args|
          ARGV.replace([*args, 'w'])
          expect { described_class.new.parse_command_line }.to raise_error(RockBooks::FormatError)
        end

        ENV['ROCKBOOKS_OPTIONS'] = '-f pdf'
        ARGV.replace(['-f', 'clear', 'w'])
        expect { described_class.new.parse_command_line }.to raise_error(RockBooks::FormatError)
        ENV.delete('ROCKBOOKS_OPTIONS')

        # Unknown or emptied format fails every command (-h, proj, check) and before -v dump.
        [['-f', 'bogus'], ['-f', 'clear']].each do |bad_args|
          [['-h'], ['proj'], ['check']].each do |cmd_args|
            ARGV.replace([*bad_args, '-v', 'true', *cmd_args])
            expect do
              expect { described_class.new.parse_command_line }.to raise_error(RockBooks::FormatError)
            end.not_to output(/Run Options:/).to_stderr
          end
        end

        # Through Main#call: FormatError prints cleanly to stderr with exit -1 and no backtrace.
        ARGV.replace(['-f=html', 'w'])
        expect do
          expect { described_class.new.call }.to raise_error(SystemExit) { |e| expect(e.status).to eq(-1) }
        end.to output(
          a_string_matching(/\A-+\nUnknown output format '=html'.*Use '-f html' or '--format=html'/m)
            .and(satisfy { |s| !/\.rb:\d+/.match?(s) })
        ).to_stderr
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'shows help and does nothing else for -h with commands, extra args, or -s' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')
        expect(RockBooks::BookSetReporter).not_to receive(:new)
        allow(RockBooks::CommandLineInterface).to receive(:new).and_wrap_original do |orig, *args|
          orig.call(*args).tap { |cli| expect(cli).not_to receive(:run_shell) }
        end

        [['w', '-h'], ['-h', 'foo'], ['-s', '-h']].each do |args|
          ARGV.replace(args)
          expect { described_class.new.call }.to output(/Command Line Switches/).to_stdout
        end

        ENV['ROCKBOOKS_OPTIONS'] = '-s'
        ARGV.replace(['-h'])
        expect { described_class.new.call }.to output(/Command Line Switches/).to_stdout
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'accepts .json and .yaml input files via -i/--input for check and write_reports' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')
        book_set = RockBooks::BookSetLoader.load(sample_input_dir)
        Dir.mktmpdir do |dir|
          json_file = File.join(dir, 'books.json')
          yaml_file = File.join(dir, 'books.yaml')
          File.write(json_file, book_set.to_json(content: 'documents'))
          File.write(yaml_file, book_set.to_yaml(content: 'data'))

          ARGV.replace(['--input', json_file, 'check'])
          expect { described_class.new.call }.to output(/No errors found in 3 journal\(s\)/).to_stdout

          txt_out = File.join(dir, 'out-txt')
          yaml_out = File.join(dir, 'out-yaml')
          ARGV.replace(['-i', sample_input_dir, '-r', sample_receipt_dir, '-o', txt_out, '-f', 'txt', 'w'])
          suppress_output { described_class.new.call }

          ARGV.replace(['-i', yaml_file, '-r', sample_receipt_dir, '-o', yaml_out, '-f', 'txt', 'w'])
          suppress_output { described_class.new.call }

          # Strip the generated timestamp line so reports from .txt and .yaml inputs compare identically.
          normalize = ->(path) { File.read(path).sub(/^Report generated: .*/, 'Report generated: TIME') }
          expect(normalize.(File.join(yaml_out, 'txt', 'balance_sheet.txt')))
            .to eq(normalize.(File.join(txt_out, 'txt', 'balance_sheet.txt')))
          expect(normalize.(File.join(yaml_out, 'txt', 'income_statement.txt')))
            .to eq(normalize.(File.join(txt_out, 'txt', 'income_statement.txt')))
        end
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end

    it 'parses --content and --default_spacing and runs export_data via CLI and shell' do
      original_argv = ARGV.dup
      original_env = ENV['ROCKBOOKS_OPTIONS']
      begin
        ENV.delete('ROCKBOOKS_OPTIONS')

        ARGV.replace(['--content', 'DATA', 'exp', 'json'])
        opts = described_class.new.parse_command_line
        expect(opts.export_content).to eq('data')
        expect(opts.default_spacing).to be_nil

        ARGV.replace(%w[--default_spacing true exp txt])
        expect(described_class.new.parse_command_line.default_spacing).to be true

        ARGV.replace(%w[--default_spacing false exp txt])
        expect(described_class.new.parse_command_line.default_spacing).to be false

        ARGV.replace(['--content', 'results', 'exp', 'json'])
        expect { described_class.new.parse_command_line }
          .to raise_error(OptionParser::InvalidArgument, /documents, data/)

        # CLI export_data does not require receipts directory, ignores -f, and keeps -v off stdout.
        Dir.mktmpdir do |dir|
          ENV['ROCKBOOKS_OPTIONS'] = '-f pdf'
          ARGV.replace(['-v', 'true', '-i', sample_input_dir, '-r', '/no/such/receipts', 'exp', 'json', '-'])
          _result, out, err = capture_output { described_class.new.call }
          expect(err).to include('Run Options:')
          expect(JSON.parse(out)['content']).to eq('documents')

          yaml_out = File.join(dir, 'data.yaml')
          ARGV.replace([
            '-i', sample_input_dir, '-r', '/no/such/receipts',
            '--content', 'data', 'export_data', 'yaml', yaml_out
          ])
          expect { described_class.new.call }.to output("Wrote #{yaml_out}\n").to_stdout
          expect(YAML.safe_load_file(yaml_out)['content']).to eq('data')

          txt_out = File.join(dir, 'regenerated-txt')
          ARGV.replace([
            '-i', yaml_out, '-r', '/no/such/receipts', '--default_spacing', 'true', 'exp', 'txt', txt_out
          ])
          expect { described_class.new.call }.to output("Wrote 4 file(s) to #{txt_out}\n").to_stdout
          expect(RockBooks::BookSetLoader.load(txt_out).journals.size).to eq(3)

          # Mismatched CLI flags fail cleanly with a non-zero exit.
          ARGV.replace(['-i', sample_input_dir, '--content', 'data', 'exp', 'txt', File.join(dir, 'bad')])
          expect do
            expect { described_class.new.call }.to raise_error(SystemExit)
          end.to output(/not valid for 'txt'/).to_stderr

          # Interactive shell dispatch with **kwargs forwarding, startup flags, and clean error output.
          shell_opts = OpenStruct.new(
            input_dir:         sample_input_dir,
            output_dir:        dir,
            receipt_dir:       sample_receipt_dir,
            extra_output_line: true,
            do_receipts:       false,
            export_content:    'data',
            interactive_mode:  true
          )
          cli = RockBooks::CommandLineInterface.new(shell_opts)
          expect(cli).to respond_to(:exp, :export_data)

          shell_json = File.join(dir, 'shell-data.json')
          expect(cli.exp(:json, shell_json)).to eq(shell_json)
          expect(JSON.parse(File.read(shell_json))['content']).to eq('data')

          shell_txt = File.join(dir, 'shell-txt')
          written = cli.export_data(:txt, shell_txt, default_spacing: false)
          expect(written.size).to eq(4)

          stdout_return = nil
          expect { stdout_return = cli.exp(:json, '-', content: 'documents') }
            .to output(/"content": "documents"/).to_stdout
          expect(stdout_return).to be_nil

          expect { expect(cli.exp(:yml)).to be_nil }
            .to output(/Unsupported export format :yml/).to_stderr
          expect { expect(cli.exp(:txt, '-')).to be_nil }
            .to output(/Stdout destination '-' is not supported for 'txt'/).to_stderr
          expect { expect(cli.exp(:txt, shell_txt, content: 'data')).to be_nil }
            .to output(/not valid for 'txt'/).to_stderr
        end
      ensure
        ARGV.replace(original_argv)
        ENV['ROCKBOOKS_OPTIONS'] = original_env
      end
    end
  end
end
