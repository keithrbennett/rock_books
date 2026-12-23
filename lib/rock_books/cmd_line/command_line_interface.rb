# frozen_string_literal: true

require 'forwardable'
require 'ostruct'

require_relative '../constants'
require_relative '../errors/error'
require_relative '../errors/format_error'
require_relative '../reports/book_set_reporter'
require_relative '../reports/helpers/text_report_helper'
require_relative '../reports/output_formats'
require_relative '../helpers/book_set_loader'
require_relative 'data_exporter'
require_relative 'help_text'
require_relative 'receipts_command'
require_relative 'run_options_validator'

module RockBooks
  class CommandLineInterface
    extend Forwardable

    attr_reader :interactive_mode, :run_options, :verbose_mode


    Command = Struct.new(:min_string, :max_string, :action, :takes_args) do
      def initialize(min_string, max_string, action, takes_args: false)
        super(min_string, max_string, action, takes_args)
      end
    end


    class BadCommandError < Error; end


    # Enable use of some BookSet methods in shell with long and short aliases:

    def_delegator :book_set, :all_acct_amounts
    def_delegator :book_set, :all_acct_amounts, :aaa

    def_delegator :book_set, :all_entries
    def_delegator :book_set, :all_entries, :ae

    def_delegator :book_set, :chart_of_accounts
    def_delegator :book_set, :chart_of_accounts, :chart

    # For conveniently finding the project on Github from the shell
    PROJECT_URL = 'https://github.com/keithrbennett/rock_books'

    def initialize(run_options)
      @run_options = run_options
      @interactive_mode = !!run_options.interactive_mode
      @verbose_mode = run_options.verbose_mode
      @default_format_hint_shown = false

      validate_run_options(run_options)
      # book_set is set with a lazy initializer
    end

    def validate_run_options(options)
      return if options.suppress_command_line_validation

      # The command to show the project page does not use the directories.
      return if find_command_action(ARGV[0]) == find_command_action('proj')

      # The check and export_data commands do not use the receipts directory.
      action = find_command_action(ARGV[0])
      uses_receipts = interactive_mode ||
        ![find_command_action('check'), find_command_action('exp')].include?(action)
      RunOptionsValidator.validate(options, uses_receipts: uses_receipts)
    end

    def print_help
      puts HELP_TEXT
    end

    def enclose_in_hyphen_lines(string)
      hyphen_line = "#{'-' * 80}\n"
      hyphen_line + string + "\n" + hyphen_line
    end

    # Pry will output the content of the method from which it was called.
    # This small method exists solely to reduce the amount of pry's output
    # that is not needed here.
    def run_pry
      binding.pry # rubocop:disable Lint/Debugger

      # the seemingly useless line below is needed to avoid pry's exiting
      # (see https://github.com/deivid-rodriguez/pry-byebug/issues/45)
      _a = nil
    end

    # Runs a pry session in the context of this object.
    # Commands and options specified on the command line can also be specified in the shell.
    def run_shell
      begin
        require 'pry'
      rescue LoadError
        message = "The 'pry' gem and/or one of its prerequisites, required for running the shell, " \
          'was not found. Please `gem install pry` or, if necessary, `sudo gem install pry`.'
        raise Error, message
      end

      print_help

      # Enable the line below if you have any problems with pry configuration being loaded
      # that is messing up this runtime use of pry:
      # Pry.config.should_load_rc = false

      # Strangely, this is the only thing I have found that successfully suppresses the
      # code context output, which is not useful here. Anyway, this will differentiate
      # a pry command from a DSL command, which _is_ useful here.
      Pry.config.command_prefix = '%'

      run_pry
    end

    # Look up the command name and, if found, run it. If not, execute the passed block.
    def attempt_command_action(command, *, **, &error_handler_block)
      no_command_specified = command.nil?
      command = 'help' if no_command_specified

      action = find_command_action(command)
      result = nil

      if action
        result = action.(*, **)
      else
        error_handler_block.call
        nil
      end

      if no_command_specified
        puts enclose_in_hyphen_lines('! No operations specified !')
      end
      result
    end

    # For use by the shell when the user types the DSL commands
    def method_missing(method_name, *method_args, **kwargs)
      attempt_command_action(method_name.to_s, *method_args, **kwargs) do
        puts(%("#{method_name}" is not a valid command or option. ) \
          << 'If you intend for this to be a string literal, ' \
          << 'use quotes or %q{}/%Q{}.')
      end
    end

    def respond_to_missing?(method_name, include_private = false)
      !find_command_action(method_name.to_s).nil? || super
    end

    # Processes the command (ARGV[0]) and any relevant options (ARGV[1..-1]).
    #
    # CAUTION! In interactive mode, any strings entered (e.g. a network name) MUST
    # be in a form that the Ruby interpreter will recognize as a string,
    # i.e. single or double quotes, %q, %Q, etc.
    # Otherwise it will assume it's a method name and pass it to method_missing!
    def process_command_line
      command_name = ARGV[0]
      args = ARGV[1..] || []
      command = find_command(command_name)
      if command && !command.takes_args && args.any?
        print_help
        raise BadCommandError, "Command '#{command_name}' takes no arguments; got #{args.inspect}."
      end

      attempt_command_action(command_name, *args) do
        print_help
        raise BadCommandError,
          %(! Unrecognized command. Command was #{ARGV.first.inspect} and options were #{ARGV[1..].inspect}.)
      end
    end

    def quit
      if interactive_mode
        exit(0)
      else
        puts 'This command can only be run in shell mode.'
      end
    end

    def cmd_c
      puts chart_of_accounts.report_string
    end

    # Validates the input files without writing reports. Always reads the files, even
    # if the book set is already loaded, so that it can be repeated in the shell after edits.
    def cmd_check
      load_data
      puts "No errors found in #{book_set.journals.size} journal(s) " \
        "with #{book_set.journals.sum { |journal| journal.entries.size }} transaction(s)."
    end

    def cmd_h
      print_help
    end

    def cmd_j
      journal_names = book_set.journals.map(&:short_name)
      interactive_mode ? journal_names : ap(journal_names)
    end

    def book_set
      @book_set ||= load_data
    end

    def load_data
      @book_set = nil # so that if loading fails, later shell commands do not use the outdated data
      @book_set = BookSetLoader.load(run_options)
    end
    alias reload_data load_data


    def cmd_rel
      reload_data
      nil
    end

    # All reports as Ruby objects; only makes sense in shell mode.
    def cmd_rep
      unless run_options.interactive_mode
        raise Error, "Option 'all_reports' is only available in shell mode. Try 'write_reports'."
      end

      os = OpenStruct.new(BookSetReporter.all_reports(book_set, run_options: run_options))

      # add hash methods for convenience
      def os.keys = to_h.keys
      def os.values = to_h.values

      # to access as array, e.g. `a.at(1)`
      def os.at(index) = public_send(keys[index])

      os
    end

    def cmd_proj
      puts PROJECT_URL
    end

    def cmd_rec(options)
      unless RockBooks.receipts_enabled?(run_options)
        raise Error, 'Receipt processing was requested but has been disabled with --receipts false.'
      end

      ReceiptsCommand.new(
        receipt_dir:      run_options.receipt_dir,
        interactive_mode: interactive_mode
      ).call(options.first) { all_entries }
    end

    def cmd_exp(*args, **kwargs)
      DataExporter.new(run_options: run_options, interactive_mode: interactive_mode)
        .call(*args, **kwargs) { book_set }
    rescue Error => e
      raise unless interactive_mode

      $stderr.puts e.message
      nil
    end

    def cmd_w(*args)
      formats = resolve_w_formats(args)
      used_default = args.empty? && startup_formats.nil?
      BookSetReporter.new(book_set, run_options: run_options, formats: formats).generate
      print_default_format_hint if used_default
      nil
    rescue FormatError => e
      raise unless interactive_mode

      $stderr.puts e.message
      nil
    end

    def cmd_x
      quit
    end

    def commands
      @commands ||= [
        Command.new('rec',  'receipts',          ->(*options)  { cmd_rec(options)  }, takes_args: true),
        Command.new('rep',  'reports',           ->(*_options) { cmd_rep           }),
        Command.new('w',    'write_reports',     ->(*options)        { cmd_w(*options)        }),
        Command.new('exp',  'export_data',       ->(*args, **kwargs) { cmd_exp(*args, **kwargs) },
          takes_args: true),
        Command.new('c',    'chart_of_accounts', ->(*_options) { cmd_c             }),
        Command.new('jo',   'journals',          ->(*_options) { cmd_j             }),
        Command.new('che',  'check',             ->(*_options) { cmd_check         }),
        Command.new('h',    'help',              ->(*_options) { cmd_h             }),
        Command.new('proj', 'project_page',      ->(*_options) { cmd_proj          }),
        Command.new('q',    'quit',              ->(*_options) { cmd_x             }),
        Command.new('rel',  'reload_data',       ->(*_options) { cmd_rel           }),
        Command.new('x',    'xit',               ->(*_options) { cmd_x             }),
      ]
    end

    def find_command(command_string)
      return nil if command_string.nil?

      commands.detect do |cmd|
        cmd.max_string.start_with?(command_string) &&
          command_string.length >= cmd.min_string.length # e.g. 'c' by itself should not work
      end
    end

    def find_command_action(command_string)
      find_command(command_string)&.action
    end

    # If a post-processor has been configured (e.g. YAML or JSON), use it.
    def post_process(object)
      post_processor ? post_processor.(object) : object
    end

    def post_processor
      run_options.post_processor
    end


    # Convenience Method(s)

    # Easier than remembering and typing Date.iso8601.
    def td(date_string)
      Date.iso8601(date_string)
    end

    def call
      # By this time, the Main class has removed the command line options, and all that is left
      # in ARGV is the commands and their options.
      if @interactive_mode
        run_shell
      else
        process_command_line
      end
    rescue BadCommandError => e
      separator_line = "! #{'-' * 75} !\n"
      puts "#{separator_line}#{e}\n#{separator_line}"
      exit(-1)
    end

    private def startup_formats
      run_options.respond_to?(:output_formats) ? run_options.output_formats : nil
    end

    private def resolve_w_formats(args)
      return startup_formats if args.empty?

      raw = args.size == 1 ? args.first : args
      OutputFormats.parse_replacement(raw)
    end

    private def print_default_format_hint
      return if interactive_mode && @default_format_hint_shown

      hint = OutputFormats.default_hint(mode: interactive_mode ? :shell : :cli)
      return unless hint

      $stderr.puts hint
      @default_format_hint_shown = true
    end
  end
end
