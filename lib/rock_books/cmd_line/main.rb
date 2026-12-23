# frozen_string_literal: true

require 'amazing_print'
require 'optparse'
require 'shellwords'

require_relative '../constants'
require_relative '../errors/error'
require_relative '../documents/book_set'
require_relative '../reports/output_formats'
require_relative '../serialization/serializer'
require_relative 'command_line_interface'

module RockBooks
  class Main
    def options_with_defaults
      options = OpenStruct.new
      options.input_dir   = DEFAULT_INPUT_DIR
      options.output_dir  = DEFAULT_OUTPUT_DIR
      options.receipt_dir = DEFAULT_RECEIPT_DIR
      options.extra_output_line = DEFAULT_EXTRA_LINE_ENABLED
      options.do_receipts = true
      options
    end

    # Validates and expands a directory option's value. Like any invalid option, a
    # rejected value fails even with -h or the proj command.
    #
    # File.expand_path('') is the current directory, so a blank value (e.g. from an
    # unset shell variable) is rejected rather than expanded.
    #
    # OptionParser passes the short attached form "-o=DIR" through as the value "=DIR"
    # (and "-o=" as "="), which would name a directory starting with '='. The handler
    # sees only the value, so it cannot tell that from "--output_dir==DIR" or
    # "-o =DIR"; any value starting with '=' is rejected rather than guessed at. A
    # directory whose name really starts with '=' can be given as ./=NAME.
    def expand_dir_option(value, description, short_option, long_option, placeholder: 'DIR')
      # The explanation is a separate argument: for the --option=value form, OptionParser
      # replaces the first argument with the option text, which would drop it.
      invalid = ->(reason) { OptionParser::InvalidArgument.new(value.inspect, "(#{reason})") }

      # .b: strip would raise ArgumentError on a string with invalid UTF-8 bytes.
      raise invalid.("#{description} must not be blank") if value.b.delete_prefix('=').strip.empty?

      if value.start_with?('=')
        raise invalid.("#{description} must not start with '='; use #{short_option} #{placeholder}, " \
          "#{short_option}#{placeholder}, or #{long_option}=#{placeholder} " \
          "(for a name starting with '=', use ./=NAME)")
      end

      File.expand_path(value)
    end

    def prepend_environment_options
      env_opt_string = ENV['ROCKBOOKS_OPTIONS']
      if env_opt_string
        args_to_prepend = Shellwords.shellsplit(env_opt_string)
        ARGV.unshift(args_to_prepend).flatten!
      end
    end

    # Parses the command line with Ruby's internal 'optparse'.
    # OptionParser#parse! removes what it processes from ARGV, which simplifies our command parsing.
    def parse_command_line
      prepend_environment_options
      options = options_with_defaults
      selected_formats = nil
      help_requested = false

      OptionParser.new do |parser|
        parser.on('-h', '--help', 'Show help') do |_help_requested|
          help_requested = true
          options.suppress_command_line_validation = true
        end

        parser.on(
          '-e', '--extra_output_line BOOLEAN', TrueClass,
          'Include an extra line separating transactions in the output, ' \
          "default: #{DEFAULT_EXTRA_LINE_ENABLED}"
        ) do |v|
          options.extra_output_line = v
        end

        format_description = "Output formats (#{OutputFormats.names.join(', ')}, " \
          "or '#{OutputFormats::CLEAR_KEYWORD}'), repeatable, " \
          "default: #{OutputFormats::DEFAULT_NAMES.join(', ')}"
        parser.on('-f', '--format FORMATS', format_description) do |v|
          selected_formats = OutputFormats.apply_cli_value(selected_formats, v)
        end

        parser.on('-i', '--input PATH',
          "Input directory of .txt files or a .json/.yaml/.yml file, default: '#{DEFAULT_INPUT_DIR}'") do |v|
          options.input_dir = expand_dir_option(v, 'input path', '-i', '--input', placeholder: 'PATH')
        end

        parser.on('-o', '--output_dir DIR',
          "Output directory to which report files will be written, default: '#{DEFAULT_OUTPUT_DIR}'") do |v|
          options.output_dir = expand_dir_option(v, 'output directory', '-o', '--output_dir')
        end

        parser.on('-r', '--receipt_dir DIR',
          "Directory root from which to find receipt filespecs, default: '#{DEFAULT_RECEIPT_DIR}'") do |v|
          options.receipt_dir = expand_dir_option(v, 'receipt directory', '-r', '--receipt_dir')
        end

        parser.on('-s', '--shell', 'Start interactive shell') do |_v|
          options.interactive_mode = true
        end

        parser.on('-v', '--verbose BOOLEAN', TrueClass, 'Verbose mode, default: false') do |v|
          options.verbose_mode = v
        end

        parser.on('', '--content KIND',
          'Export content kind for export_data (documents or data), default: documents') do |v|
          normalized = v.b.strip.downcase
          unless Serialization::Serializer::CONTENT_KINDS.include?(normalized)
            raise OptionParser::InvalidArgument.new(
              v.inspect,
              "(must be one of: #{Serialization::Serializer::CONTENT_KINDS.join(', ')})"
            )
          end

          options.export_content = normalized
        end

        parser.on(
          '', '--default_spacing BOOLEAN', TrueClass,
          'Add blank lines in export_data txt output when documents have no comments/spacing, ' \
          'default: false'
        ) do |v|
          options.default_spacing = v
        end

        parser.on(
          '', '--receipts BOOLEAN', TrueClass,
          'Include or disable receipt reporting and validation, default: true'
        ) do |v|
          options.do_receipts = v
        end
      end.parse!

      finalized_formats = OutputFormats.finalize_cli_selection(selected_formats)
      options.output_formats = finalized_formats if finalized_formats

      if help_requested
        options.interactive_mode = false
        ARGV.replace(['h'])
      end

      if options.verbose_mode
        $stderr.puts 'Run Options:'
        $stderr.puts options.to_h.ai
      end

      options
    end

    def call
      run_options = parse_command_line
      if ARGV.empty? && !run_options.interactive_mode
        ARGV << 'h'
        run_options.suppress_command_line_validation = true
      end
      CommandLineInterface.new(run_options).call
    rescue RockBooks::Error, OptionParser::ParseError => e
      $stderr.puts \
        <<~HEREDOC
          #{'-' * 79}
          #{e}
          #{'-' * 79}
        HEREDOC

      exit(-1)
    rescue => e
      $stderr.puts \
      <<~HEREDOC
        #{e.backtrace.join("\n")}

        #{'-' * 79}
        #{e}
        #{'-' * 79}

        HEREDOC

      exit(-1)
    end
  end
end
