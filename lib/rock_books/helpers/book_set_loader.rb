# frozen_string_literal: true

require_relative '../documents/book_set'
require_relative '../errors/error_collector'
require_relative '../text/chart_of_accounts_parser'
require_relative '../text/journal_parser'
require_relative '../validation/book_set_validator'
require_relative 'parse_helper'

module RockBooks
  # Entry point is `load` method. Loads a BookSet from either a directory of *.txt
  # documents or a single canonical .json, .yaml, or .yml input file.
  module BookSetLoader
    DOC_TYPES = [ChartOfAccounts::DOC_TYPE, *Journal::DOC_TYPES].freeze
    RESERVED_SHORT_NAMES = Validation::BookSetValidator::RESERVED_SHORT_NAMES

    # @return a hash whose keys are the filespecs of the directory's *.txt files
    #   and values are their lines, as returned by ParseHelper.read_lines
    # Raises an error reporting all the files that are not valid UTF-8.
    module_function def read_input_files(directory)
      collector = ErrorCollector.new
      lines_by_file = Dir[File.join(directory, '*.txt')].to_h do |filespec|
        [filespec, collector.collect { ParseHelper.read_lines(filespec) }]
      end
      collector.raise_if_any
      lines_by_file
    end

    # @param lines_by_file a hash as returned by read_input_files
    # @return a hash whose keys are the filespecs and values are the document types
    module_function def document_types(lines_by_file)
      lines_by_file.transform_values { |lines| ParseHelper.find_document_type(lines) }
    end

    # Raises an error reporting all the files whose document type is specified but not valid; they would otherwise
    # be silently excluded. Files that do not specify one, such as notes, are excluded intentionally.
    module_function def validate_document_types(lines_by_file, files_with_types)
      collector = ErrorCollector.new
      files_with_types.each do |filespec, doc_type|
        # If the type is valid, the file will be parsed, and any other @doc_type lines validated then.
        next if DOC_TYPES.include?(doc_type)

        lines_by_file[filespec].each_with_index do |line, index|
          collector.collect { validate_document_type_line(line, "in '#{filespec}' (line #{index + 1})") }
        end
      end
      collector.raise_if_any
    end

    module_function def validate_document_type_line(line, location)
      if ParseHelper::DOC_TYPE_REGEX.match?(line)
        doc_type = ParseHelper.document_type_in_line(line)
        return if DOC_TYPES.include?(doc_type)

        raise Error, "Invalid @doc_type value '#{doc_type}' #{location}. " \
          "Must be one of: #{DOC_TYPES.join(', ')}."
      elsif ParseHelper::MALFORMED_DOC_TYPE_REGEX.match?(line)
        raise Error, "Malformed directive '#{line.strip}' #{location}. " \
          "Must be in the form '@doc_type: value'."
      end
    end

    module_function def validate_chart_account_count(chart_of_account_files)
      size = chart_of_account_files.size

      if size == 0
        raise Error, "Chart of accounts file not found in input directory.\n " \
          "Does it have a '@doc_type: chart_of_accounts' line?"
      elsif size > 1
        raise Error, "Expected only 1 chart of accounts file but found: #{chart_of_account_files}."
      end
    end

    module_function def validate_journal_file_count(journal_files, directory)
      if journal_files.empty?
        raise Error, "No journal files found in directory #{directory}. " \
          "A journal file must contain the line '@doc_type: journal'"
      end
    end

    module_function def select_files_of_type(files_with_types, *target_doc_types)
      files_with_types.select { |_filespec, doc_type| target_doc_types.include?(doc_type) }.keys
    end

    # Loads a BookSet from either a canonical JSON/YAML input file (.json, .yaml, .yml)
    # or a directory of *.txt files (using @doc_type to identify the chart of accounts
    # and journals; files without @doc_type or with another extension are ignored).
    #
    # Accepts either a path String (or Pathname) or an options object responding to :input_dir.
    # If there are errors in the input, raises a single error reporting all of them.
    module_function def load(input_dir_or_options, stderr: $stderr)
      input_path = input_dir_or_options.respond_to?(:input_dir) ?
        input_dir_or_options.input_dir : input_dir_or_options
      input_path = input_path.to_path if input_path.respond_to?(:to_path)

      unless input_path.is_a?(String) && !input_path.b.strip.empty?
        raise Error, "Input path #{input_path.inspect} must be a non-empty String."
      end

      if input_path.include?("\0")
        raise Error, "Input path #{input_path.inspect} contains a null byte."
      end

      if File.file?(input_path)
        unless RockBooks.data_file_path?(input_path)
          raise Error, "Input file '#{input_path}' must be a .json, .yaml, or .yml file, " \
            'or pass a directory of .txt files.'
        end

        require_relative '../serialization/data_loader'
        return Serialization::DataLoader.from_file(input_path, stderr: stderr)
      end

      return load_text_directory(input_path, stderr: stderr) if File.directory?(input_path)

      if File.exist?(input_path)
        raise Error, "Input path '#{input_path}' must be a directory of .txt files " \
          'or a .json, .yaml, or .yml file.'
      end

      raise Error, "Input path '#{input_path}' does not exist."
    end

    module_function def load_text_directory(input_dir, stderr: $stderr)
      # Each file is read only once, so its type and its contents come from the same read.
      lines_by_file = read_input_files(input_dir)
      files_with_types = document_types(lines_by_file)
      collector = ErrorCollector.new
      collector.collect { validate_document_types(lines_by_file, files_with_types) }

      chart_of_account_files = select_files_of_type(files_with_types, ChartOfAccounts::DOC_TYPE)
      collector.collect { validate_chart_account_count(chart_of_account_files) }

      journal_files = select_files_of_type(files_with_types, *Journal::DOC_TYPES)
      collector.collect { validate_journal_file_count(journal_files, input_dir) }

      collector.raise_if_any unless chart_of_account_files.one?

      chart_filespec = chart_of_account_files.first
      chart_result = Text::ChartOfAccountsParser.parse(
        lines_by_file[chart_filespec],
        filespec:        chart_filespec,
        error_collector: collector
      )

      journal_results = journal_files.map do |filespec|
        Text::JournalParser.parse(
          chart_result.lookup,
          lines_by_file[filespec],
          filespec:        filespec,
          error_collector: collector,
          stderr:          stderr
        )
      end

      Validation::BookSetValidator.validate_book_set_names(
        journals:             journal_results,
        chart_text_file_name: File.basename(chart_filespec),
        error_collector:      collector
      )
      collector.raise_if_any

      BookSet.new(
        chart_of_accounts: chart_result.chart,
        journals:          journal_results.map(&:journal)
      )
    end
  end
end
