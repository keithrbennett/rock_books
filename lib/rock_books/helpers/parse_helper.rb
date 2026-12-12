# frozen_string_literal: true

require_relative '../errors/error'

module RockBooks
  module ParseHelper
    BYTE_ORDER_MARK = "\uFEFF"

    DOC_TYPE_REGEX = /\A\s*@doc_type:/

    # Matches @doc_type and probable misspellings of it, e.g. '@doctype', '@Doc-Type', '@doc_typ', '@doc_tyep'.
    # If the words are separated by a space, the line could be ordinary text, so it must also have a colon,
    # or nothing but a valid type after the name.
    DOC_TYPE_NAME_REGEX = /
      @doc(ument)?
      (
        [._-]*t[ype]{1,4}(?![\w.-]) |
        \s+t[ype]{1,4}(\s*:|\s+(chart_of_accounts|(general_)?journal)\s*\z)
      )
    /xi

    # Lines probably intended to be a @doc_type directive, but with the name misspelled, the colon missing or
    # misplaced, or the '@' missing. Without the '@', only the exact name with a colon is recognized, since
    # files of notes could contain anything similar. Lines matching DOC_TYPE_REGEX also match this.
    MALFORMED_DOC_TYPE_REGEX = /\A\s*(#{DOC_TYPE_NAME_REGEX}|doc_type\s*:)/i

    # @return the lines of the file, which must be UTF-8, without line endings or a leading byte order mark
    module_function def read_lines(filespec)
      # Read as binary because the 'bom|utf-8' encoding raises an ArgumentError if the file is UTF-16.
      content = File.binread(filespec).force_encoding(Encoding::UTF_8)
      # Text in UTF-16 without a byte order mark can be valid UTF-8, but contains null characters.
      unless content.valid_encoding? && !content.include?("\0")
        raise Error, "Input file '#{filespec}' is not valid UTF-8 text."
      end

      content.delete_prefix(BYTE_ORDER_MARK).lines(chomp: true)
    end

    module_function def find_document_type(document_lines)
      doc_type_line = document_lines.detect { |line| DOC_TYPE_REGEX.match?(line) }
      doc_type_line && document_type_in_line(doc_type_line)
    end

    module_function def document_type_in_line(line)
      line.sub(DOC_TYPE_REGEX, '').strip
    end
  end
end
