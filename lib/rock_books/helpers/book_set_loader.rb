# frozen_string_literal: true

require_relative '../documents/book_set'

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

    module_function def validate_journals(journals)
      seen_short_names = {}
      journals.each do |journal|
        file_info = journal.filespec ? " (#{journal.filespec})" : ''
        if journal.short_name.nil? || journal.short_name.empty?
          title_label = (journal.title.nil? || journal.title.empty?) ? '(untitled)' : journal.title
          raise Error, "Journal '#{title_label}'#{file_info} is missing a required @short_name."
        end

        normalized_short_name = journal.short_name.downcase

        if RESERVED_SHORT_NAMES.include?(normalized_short_name)
          raise Error, "Journal @short_name '#{journal.short_name}'#{file_info} " \
            'conflicts with a built-in report name.'
        end

        if journal.title.nil? || journal.title.empty?
          raise Error, "Journal '#{journal.short_name}'#{file_info} is missing a required @title."
        end

        if seen_short_names.key?(normalized_short_name)
          first_file = seen_short_names[normalized_short_name]
          conflict_info = [first_file, journal.filespec].compact.join(' and ')
          suffix = conflict_info.empty? ? '' : " (#{conflict_info})"
          raise Error, "Duplicate journal @short_name '#{journal.short_name}' found#{suffix}."
        end

        seen_short_names[normalized_short_name] = journal.filespec
      end
    end

    # Uses all *.txt files in the specified directory; uses @doc_type to determine which
    # is the chart of accounts and which are journals.
    # To exclude a file, make the extension something other than .txt.
    module_function def load(run_options)
      # Each file is read only once, so its type and its contents come from the same read.
      lines_by_file = read_input_files(run_options.input_dir)
      files_with_types = document_types(lines_by_file)

      chart_of_account_files = select_files_of_type(files_with_types, 'chart_of_accounts')
      validate_chart_account_count(chart_of_account_files)

      # include 'journal' and 'general_journal'
      journal_files = select_files_of_type(files_with_types, /journal/)
      validate_journal_file_count(journal_files, run_options.input_dir)

      chart_filespec = chart_of_account_files.first
      chart_of_accounts = ChartOfAccounts.new(lines_by_file[chart_filespec], filespec: chart_filespec)
      journals = journal_files.map do |filespec|
        Journal.new(chart_of_accounts, lines_by_file[filespec], filespec: filespec)
      end
      validate_journals(journals)
      BookSet.new(run_options, chart_of_accounts, journals)
    end
  end
end
