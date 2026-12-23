# frozen_string_literal: true

require 'fileutils'

require_relative '../constants'
require_relative '../errors/error'
require_relative '../errors/format_error'
require_relative '../serialization/serializer'
require_relative '../text/writer'

module RockBooks
  # Implements the 'export_data' ('exp') command for both CLI and interactive shell.
  # Exports a BookSet's canonical inputs as JSON, YAML, or regenerated plain-text files.
  class DataExporter
    FORMATS = %w[json yaml txt].freeze
    CONTENT_KINDS = Serialization::Serializer::CONTENT_KINDS
    DEFAULT_CONTENT = 'documents'
    ALLOWED_KEYWORDS = %i[content default_spacing].freeze

    def initialize(book_set = nil, run_options: nil, stdout: $stdout, interactive_mode: false)
      @book_set = book_set
      @run_options = run_options
      @stdout = stdout
      @interactive_mode = interactive_mode
    end

    # @param args [Array] FORMAT [DESTINATION]
    # @param kwargs [Hash] optional shell/library overrides: content:, default_spacing:
    # @yieldreturn [BookSet] lazily loaded book set (not called if arguments are invalid)
    # @return [String, Array<String>, nil] in interactive mode, the written path (or array of
    #   paths for txt), or nil for stdout ('-'); in CLI mode, prints a status line for file/dir
    #   writes (nothing extra for '-') and returns nil.
    def call(*args, **kwargs, &book_set_loader)
      format, raw_dest, content, default_spacing = parse_and_validate_args(args, kwargs)
      book_set = resolve_book_set(book_set_loader)

      case format
      when 'json', 'yaml'
        export_structured(book_set, format: format, destination: raw_dest, content: content)
      when 'txt'
        export_text(book_set, destination: raw_dest, default_spacing: default_spacing)
      end
    end

    private def parse_and_validate_args(args, kwargs)
      unknown_keys = kwargs.keys - ALLOWED_KEYWORDS
      unless unknown_keys.empty?
        raise Error, "Unknown option(s) for export_data: #{unknown_keys.join(', ')}. " \
          "Allowed: #{ALLOWED_KEYWORDS.join(', ')}."
      end

      if args.empty?
        raise FormatError, "Missing export format. Expected one of: #{FORMATS.join(', ')}."
      end

      if args.size > 2
        raise Error, 'Too many arguments for export_data ' \
          "(expected FORMAT [DESTINATION], got #{args.size})."
      end

      format = parse_format(args[0])
      destination = args.size == 2 ? parse_destination(args[1]) : nil
      content, default_spacing = resolve_format_options(format, destination, kwargs)
      [format, destination, content, default_spacing]
    end

    private def parse_format(raw_format)
      unless raw_format.is_a?(String) || raw_format.is_a?(Symbol)
        raise FormatError, "Unsupported export format #{raw_format.inspect}. " \
          "Must be one of: #{FORMATS.join(', ')}."
      end

      format = raw_format.to_s.b.strip.downcase
      return format if FORMATS.include?(format)

      hint = format == 'yml' ? " (use 'yaml', not 'yml')" : ''
      raise FormatError, "Unsupported export format #{raw_format.inspect}#{hint}. " \
        "Must be one of: #{FORMATS.join(', ')}."
    end

    private def parse_destination(raw_dest)
      dest = raw_dest.respond_to?(:to_path) ? raw_dest.to_path : raw_dest
      unless dest.is_a?(String) && !dest.b.strip.empty?
        raise Error, "Export destination #{raw_dest.inspect} must be a non-empty path."
      end

      if dest.include?("\0")
        raise Error, "Export destination #{raw_dest.inspect} contains a null byte."
      end

      if dest != '-' && dest.start_with?('-')
        raise Error, "Export destination #{dest.inspect} must not start with '-' " \
          "(use '-' for stdout, or './#{dest}' for a path starting with '-')."
      end

      RockBooks.expand_tilde_prefix(dest)
    end

    private def resolve_format_options(format, destination, kwargs)
      cli_content = @run_options.respond_to?(:export_content) ? @run_options.export_content : nil
      cli_spacing = @run_options.respond_to?(:default_spacing) ? @run_options.default_spacing : nil

      if format == 'txt'
        # In interactive shell mode, startup --content applies only to json/yaml exports
        # so a shell started with --content can still run `exp :txt`. Explicit `content:`
        # on the call itself (and CLI --content with `exp txt`) is still rejected.
        explicit_content = if kwargs.key?(:content)
          kwargs[:content]
        elsif !@interactive_mode
          cli_content
        end
        explicit_spacing = kwargs.key?(:default_spacing) ? kwargs[:default_spacing] : cli_spacing
        resolve_txt_options(destination, explicit_content, explicit_spacing)
      else
        explicit_content = kwargs.key?(:content) ? kwargs[:content] : cli_content
        explicit_spacing = if kwargs.key?(:default_spacing)
          kwargs[:default_spacing]
        elsif !@interactive_mode
          cli_spacing
        end
        resolve_structured_options(explicit_content, explicit_spacing)
      end
    end

    private def resolve_txt_options(destination, explicit_content, explicit_spacing)
      unless explicit_content.nil?
        raise Error, "Option --content / content: is not valid for 'txt' exports " \
          '(only for json and yaml).'
      end

      if destination == '-'
        raise Error, "Stdout destination '-' is not supported for 'txt' exports " \
          '(txt exports write a directory of files).'
      end

      unless explicit_spacing.nil? || explicit_spacing == true || explicit_spacing == false
        raise Error, "Option default_spacing: must be true or false, got #{explicit_spacing.inspect}."
      end

      [nil, explicit_spacing == true]
    end

    private def resolve_structured_options(explicit_content, explicit_spacing)
      unless explicit_spacing.nil?
        raise Error, "Option --default_spacing / default_spacing: is only valid for 'txt' exports."
      end

      return [DEFAULT_CONTENT, false] if explicit_content.nil?

      unless explicit_content.is_a?(String) || explicit_content.is_a?(Symbol)
        raise Error, "Invalid export content #{explicit_content.inspect}. " \
          "Must be one of: #{CONTENT_KINDS.join(', ')}."
      end

      normalized = explicit_content.to_s.b.strip.downcase
      unless CONTENT_KINDS.include?(normalized)
        raise Error, "Invalid export content #{explicit_content.inspect}. " \
          "Must be one of: #{CONTENT_KINDS.join(', ')}."
      end

      [normalized, false]
    end

    private def resolve_book_set(book_set_loader)
      book_set = @book_set || book_set_loader&.call
      unless book_set.is_a?(BookSet)
        raise Error, "Expected BookSet, got #{book_set.class}."
      end

      book_set
    end

    private def export_structured(book_set, format:, destination:, content:)
      if destination == '-'
        serialized = serialize_book_set(book_set, format: format, content: content)
        @stdout.write(serialized)
        return nil
      end

      target_path = destination || File.join(DEFAULT_EXPORT_DIR, format, "#{content}.#{format}")
      guard_structured_destination(target_path, format, book_set)
      serialized = serialize_book_set(book_set, format: format, content: content)

      begin
        FileUtils.mkdir_p(File.dirname(target_path))
        File.binwrite(target_path, serialized.encode(Encoding::UTF_8))
      rescue SystemCallError, ArgumentError => e
        raise Error, "Cannot write export file '#{target_path}': #{e.message}"
      end

      return target_path if @interactive_mode

      @stdout.puts "Wrote #{target_path}"
      nil
    end

    private def serialize_book_set(book_set, format:, content:)
      if format == 'json'
        Serialization::Serializer.to_json(book_set, content: content)
      else
        Serialization::Serializer.to_yaml(book_set, content: content)
      end
    end

    private def export_text(book_set, destination:, default_spacing:)
      target_dir = destination || File.join(DEFAULT_EXPORT_DIR, 'txt')
      guard_text_destination(target_dir, book_set)

      written_paths = Text::Writer.write_book_set(
        book_set,
        target_dir,
        default_spacing: default_spacing
      )

      return written_paths if @interactive_mode

      @stdout.puts "Wrote #{written_paths.size} file(s) to #{target_dir}"
      nil
    end

    private def input_path
      raw = @run_options.respond_to?(:input_dir) ? @run_options.input_dir : nil
      path = raw.respond_to?(:to_path) ? raw.to_path : raw
      path.is_a?(String) && !path.empty? && !path.include?("\0") ? path : nil
    end

    private def protected_source_files(source, book_set)
      return [source] if File.file?(source)
      return [] unless File.directory?(source)

      member_paths = [book_set.chart_of_accounts.text_file_name, *book_set.journals.map(&:text_file_name)]
        .map { |name| File.join(source, name) }
      existing_files = Dir.children(source)
        .map { |name| File.join(source, name) }
        .select { |path| File.file?(path) }
      (member_paths + existing_files).uniq
    end

    private def guard_structured_destination(target_path, format, book_set)
      if File.directory?(target_path)
        raise Error, "Export destination '#{target_path}' is an existing directory; " \
          "specify a file path for #{format} export."
      end

      source = input_path
      return unless source

      protected_source_files(source, book_set).each do |src_file|
        if RockBooks.same_file_target?(target_path, src_file)
          raise Error, "Refusing to overwrite input file '#{src_file}'."
        end
      end
    rescue SystemCallError => e
      raise Error, "Cannot write export file '#{target_path}': #{e.message}"
    end

    private def guard_text_destination(target_dir, book_set)
      if (File.exist?(target_dir) || File.symlink?(target_dir)) && !File.directory?(target_dir)
        raise Error, "Export destination '#{target_dir}' is not a directory."
      end

      filenames = [book_set.chart_of_accounts.text_file_name, *book_set.journals.map(&:text_file_name)]
      filenames.each do |name|
        target_file = File.join(target_dir, name)
        if File.directory?(target_file)
          raise Error, "Cannot write text file '#{target_file}': target is an existing directory."
        end
      end

      source = input_path
      return unless source

      if File.directory?(source) && RockBooks.same_file_target?(target_dir, source)
        raise Error, "Refusing to overwrite input directory '#{source}'."
      end

      source_files = protected_source_files(source, book_set)
      return if source_files.empty?

      filenames.each do |name|
        target_file = File.join(target_dir, name)
        source_files.each do |src_file|
          if RockBooks.same_file_target?(target_file, src_file)
            raise Error, "Refusing to overwrite input file '#{src_file}'."
          end
        end
      end
    rescue SystemCallError => e
      raise Error, "Cannot write text files to '#{target_dir}': #{e.message}"
    end
  end
end
