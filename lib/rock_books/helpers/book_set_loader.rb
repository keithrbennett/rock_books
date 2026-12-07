# frozen_string_literal: true

require_relative '../documents/book_set'

module RockBooks
  # Entry point is `load` method. Loads files in a directory to instantiate a BookSet.
  module BookSetLoader
    # @return a hash whose keys are the filespecs and values are the document types
    module_function def get_files_with_types(directory)
      Dir[File.join(directory, '*.txt')].to_h do |filespec|
        [filespec, ParseHelper.find_document_type_in_file(filespec)]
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

    module_function def select_files_of_type(files_with_types, target_doc_type_regex)
      files_with_types.select do |_filespec, doc_type|
        if target_doc_type_regex.is_a?(Regexp)
          target_doc_type_regex.match?(doc_type)
        else
          target_doc_type_regex == doc_type
        end
      end.keys
    end

    # Uses all *.txt files in the specified directory; uses @doc_type to determine which
    # is the chart of accounts and which are journals.
    # To exclude a file, make the extension something other than .txt.
    module_function def load(run_options)
      files_with_types = get_files_with_types(run_options.input_dir)

      chart_of_account_files = select_files_of_type(files_with_types, 'chart_of_accounts')
      validate_chart_account_count(chart_of_account_files)

      # include 'journal' and 'general_journal'
      journal_files = select_files_of_type(files_with_types, /journal/)
      validate_journal_file_count(journal_files, run_options.input_dir)

      chart_of_accounts = ChartOfAccounts.from_file(chart_of_account_files.first)
      journals = journal_files.map { |filespec| Journal.from_file(chart_of_accounts, filespec) }
      BookSet.new(run_options, chart_of_accounts, journals)
    end
  end
end
