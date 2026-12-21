# frozen_string_literal: true

require_relative '../errors/error'

module RockBooks
  # A contiguous run of blank lines and '#' comment lines preserved in a document body.
  # Every line in `text` ends with "\n" (so one blank line is "\n"), and whitespace-only
  # blank lines are normalized to empty lines.
  TextBlock = Data.define(:text)
  class TextBlock
    VALID_LINE_REGEX = /\A\s*(#.*)?\z/

    # Builds a TextBlock from an array of chomped lines.
    def self.from_lines(lines)
      unless lines.is_a?(Array) && !lines.empty? && lines.all?(String)
        raise Error, 'Text block lines must be a non-empty Array of Strings.'
      end

      new(text: lines.map { |line| "#{line}\n" }.join)
    end

    def initialize(text:)
      canonical = normalize_and_validate(text)
      super(text: canonical.freeze)
    end

    def lines
      text.lines(chomp: true).freeze
    end

    def to_h
      { 'text' => text }
    end

    private def normalize_and_validate(raw)
      unless raw.is_a?(String)
        raise Error, "Text block must be a String, got #{raw.class}."
      end

      utf8 = ensure_valid_utf8_no_nul(raw)
      normalized = utf8.gsub("\r\n", "\n")
      if normalized.include?("\r")
        raise Error, 'Text block cannot contain bare carriage returns.'
      end

      if normalized.empty?
        raise Error, 'Text block cannot be empty.'
      end

      normalized = "#{normalized}\n" unless normalized.end_with?("\n")

      normalized.lines(chomp: true).map do |line|
        unless VALID_LINE_REGEX.match?(line)
          raise Error, "Invalid line in text block (must be blank or start with '#'): #{line.inspect}"
        end

        line.strip.empty? ? "\n" : "#{line}\n"
      end.join
    end

    private def ensure_valid_utf8_no_nul(raw)
      unless raw.valid_encoding?
        raise Error, 'Text block must be valid UTF-8 without NUL bytes.'
      end

      encoded = (raw.encoding == Encoding::UTF_8) ? raw : raw.encode(Encoding::UTF_8)
      if encoded.include?("\0")
        raise Error, 'Text block must be valid UTF-8 without NUL bytes.'
      end

      encoded
    rescue EncodingError
      raise Error, 'Text block must be valid UTF-8 without NUL bytes.'
    end
  end
end
