# frozen_string_literal: true

require_relative '../documents/book_set'
require_relative '../errors/error_collector'

module RockBooks
  # Entry point is `load` method. Loads files in a directory to instantiate a BookSet.
  module BookSetLoader
    # @return a hash whose keys are the filespecs of the directory's *.txt files
    #   and values are their lines, without line endings
    module_function def read_input_files(directory)
      Dir[File.join(directory, '*.txt')].to_h do |filespec|
        [filespec, File.readlines(filespec, chomp: true)]
      end
    end

    # @param lines_by_file a hash as returned by read_input_files
    # @return a hash whose keys are the filespecs and values are the document types
    module_function def document_types(lines_by_file)
      lines_by_file.transform_values { |lines| ParseHelper.find_document_type(lines) }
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

    module_function def select_files_of_type(files_with_types, target_doc_type_regex)
      files_with_types.select do |_filespec, doc_type|
        if target_doc_type_regex.is_a?(Regexp)
          target_doc_type_regex.match?(doc_type)
        else
          target_doc_type_regex == doc_type
        end
      end.keys
    end

    RESERVED_SHORT_NAMES = %w[
      index
      balance_sheet
      income_statement
      receipts
      all_txns_by_acct
      all_txns_by_amount
      all_txns_by_date
    ].freeze

    # Raises an error reporting everything found to be wrong with the journals' names and titles.
    module_function def validate_journals(journals)
      collector = ErrorCollector.new
      seen_short_names = {}
      journals.each do |journal|
        collector.collect { validate_short_name(journal, seen_short_names) }
        collector.collect { validate_title(journal) }
      end
      collector.raise_if_any
    end

    # @param seen_short_names the filespecs of the journals already validated, by normalized short name;
    #   this journal's is added to it
    module_function def validate_short_name(journal, seen_short_names)
      return if journal.short_name_rejected?

      file_info = journal.filespec ? " (#{journal.filespec})" : ''
      if journal.short_name.nil?
        title_label = (journal.title.nil? || journal.title.empty?) ? '(untitled)' : journal.title
        raise Error, "Journal '#{title_label}'#{file_info} is missing a required @short_name."
      end

      normalized_short_name = journal.short_name.downcase

      if RESERVED_SHORT_NAMES.include?(normalized_short_name)
        raise Error, "Journal @short_name '#{journal.short_name}'#{file_info} " \
          'conflicts with a built-in report name.'
      end

      if seen_short_names.key?(normalized_short_name)
        first_file = seen_short_names[normalized_short_name]
        conflict_info = [first_file, journal.filespec].compact.join(' and ')
        suffix = conflict_info.empty? ? '' : " (#{conflict_info})"
        raise Error, "Duplicate journal @short_name '#{journal.short_name}' found#{suffix}."
      end

      seen_short_names[normalized_short_name] = journal.filespec
    end

    module_function def validate_title(journal)
      return if journal.title_rejected?
      return unless journal.title.nil? || journal.title.empty?

      file_info = journal.filespec ? " (#{journal.filespec})" : ''
      name_label = (journal.short_name.nil? || journal.short_name.empty?) ? '(untitled)' : journal.short_name
      raise Error, "Journal '#{name_label}'#{file_info} is missing a required @title."
    end

    # Uses all *.txt files in the specified directory; uses @doc_type to determine which
    # is the chart of accounts and which are journals.
    # To exclude a file, make the extension something other than .txt.
    #
    # If there are errors in the files, raises a single error reporting all of them. The one exception is
    # that without exactly one chart of accounts, the contents of the files cannot be checked.
    module_function def load(run_options)
      # Each file is read only once, so its type and its contents come from the same read.
      lines_by_file = read_input_files(run_options.input_dir)
      files_with_types = document_types(lines_by_file)
      collector = ErrorCollector.new

      chart_of_account_files = select_files_of_type(files_with_types, 'chart_of_accounts')
      collector.collect { validate_chart_account_count(chart_of_account_files) }

      # include 'journal' and 'general_journal'
      journal_files = select_files_of_type(files_with_types, /journal/)
      collector.collect { validate_journal_file_count(journal_files, run_options.input_dir) }

      collector.raise_if_any unless chart_of_account_files.one?

      chart_filespec = chart_of_account_files.first
      chart_of_accounts = ChartOfAccounts.new(lines_by_file[chart_filespec], filespec: chart_filespec,
        error_collector: collector)
      journals = journal_files.map do |filespec|
        Journal.new(chart_of_accounts, lines_by_file[filespec], filespec: filespec,
          error_collector: collector)
      end
      collector.collect { validate_journals(journals) }
      collector.raise_if_any

      BookSet.new(run_options, chart_of_accounts, journals)
    end
  end
end
