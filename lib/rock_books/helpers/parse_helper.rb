# frozen_string_literal: true

module RockBooks
  module ParseHelper
    module_function def find_document_type(document_lines)
      doc_type_line = document_lines.detect { |line| /^\s*@doc_type:/.match?(line) }
      if doc_type_line.nil?
        nil
      else
        doc_type_line.split(/^\s*@doc_type:/, 2).last.strip
      end
    end

    module_function def find_document_type_in_file(filespec)
      find_document_type(File.readlines(filespec).map(&:chomp))
    end
  end
end
