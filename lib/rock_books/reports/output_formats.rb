# frozen_string_literal: true

require_relative '../errors/format_error'
require_relative 'formats/html_format'
require_relative 'formats/json_format'
require_relative 'formats/pdf_format'
require_relative 'formats/txt_format'
require_relative 'formats/yaml_format'

module RockBooks
  module OutputFormats
    CLEAR_KEYWORD = 'clear'
    DEFAULT_NAMES = %i[html].freeze

    ALL = [
      Formats::HtmlFormat.new,
      Formats::PdfFormat.new,
      Formats::TxtFormat.new,
      Formats::JsonFormat.new,
      Formats::YamlFormat.new,
    ].freeze
    BY_NAME = ALL.to_h { |fmt| [fmt.name, fmt] }.freeze

    def self.names = ALL.map(&:name)
    def self.valid_names_list = names.join(', ')
    def self.resolve_default = DEFAULT_NAMES.map { |name| BY_NAME.fetch(name) }
    def self.canonical_order(selected) = names.select { |name| selected.include?(name) }

    def self.fetch(name)
      singleton = registered_singleton(name)
      return singleton if singleton

      unless name.is_a?(String) || name.is_a?(Symbol)
        raise FormatError, invalid_type_message(name)
      end

      raw = name.to_s
      if raw.b.strip.empty?
        raise FormatError, "No output format specified. Valid formats: #{valid_names_list}."
      end

      unless raw.valid_encoding?
        raise FormatError, "Unknown output format #{raw.inspect}. Valid formats: #{valid_names_list}."
      end

      sym = validate_token(raw.strip.downcase, allow_clear: false, cli_hint: false)
      BY_NAME.fetch(sym)
    end

    # CLI additive parser: processes formats left to right with 'clear'.
    # `current` is nil (never specified) or Array<Symbol>.
    def self.apply_cli_value(current, raw_value)
      unless raw_value.is_a?(String) || raw_value.is_a?(Symbol)
        raise FormatError, invalid_type_message(raw_value)
      end

      tokens = tokenize_string(raw_value.to_s)
      selected = current ? current.dup : []
      tokens.each do |token|
        if token == CLEAR_KEYWORD
          selected.clear
        else
          selected << validate_token(token, allow_clear: true, cli_hint: true)
        end
      end
      selected.uniq
    end

    # Validates and canonically orders the accumulated CLI format selection after option parsing.
    def self.finalize_cli_selection(selected)
      return nil if selected.nil?
      raise FormatError, invalid_type_message(selected) unless selected.is_a?(Array)

      if selected.empty?
        raise FormatError,
          "No output formats selected (selection was cleared with 'clear' and no formats followed). " \
          "Valid formats: #{valid_names_list}."
      end

      parse_replacement(selected).freeze
    end

    # Replacement parser for shell `w` and library `formats:`.
    def self.parse_replacement(input)
      items = extract_items(input)
      selected = items.flat_map do |item|
        tokenize_string(item.to_s).map { |t| validate_token(t, allow_clear: false, cli_hint: false) }
      end
      canonical_order(selected.uniq)
    end

    def self.resolve(input) = parse_replacement(input).map { |name| BY_NAME.fetch(name) }

    def self.default_hint(mode:)
      other_names = names - DEFAULT_NAMES
      return nil if other_names.empty?

      default_list = DEFAULT_NAMES.join(', ')
      other_list = other_names.join(', ')
      example = other_names.first
      prefix = "Only #{default_list} was written. Also available: #{other_list}."

      case mode
      when :cli
        "#{prefix} To choose formats, use -f/--format, " \
          "for example: rock_books -f #{DEFAULT_NAMES.first},#{example} w"
      when :shell
        "#{prefix} To write another format, pass it to w, " \
          "for example: w :#{example} or w '#{example}'"
      else
        raise ArgumentError, "Unknown hint mode: #{mode.inspect}"
      end
    end

    def self.registered_singleton(value)
      ALL.find do |fmt|
        fmt.equal?(value) || (value.is_a?(Formats::BaseFormat) && value.instance_of?(fmt.class))
      end
    end
    private_class_method :registered_singleton

    def self.extract_items(input)
      case input
      when String, Symbol
        [input]
      when Array
        if input.empty?
          raise FormatError, "No output formats selected. Valid formats: #{valid_names_list}."
        end

        input.map do |item|
          if item.is_a?(String) || item.is_a?(Symbol)
            item
          elsif (singleton = registered_singleton(item))
            singleton.name
          else
            raise FormatError, invalid_type_message(item)
          end
        end
      else
        singleton = registered_singleton(input)
        singleton ? [singleton.name] : raise(FormatError, invalid_type_message(input))
      end
    end
    private_class_method :extract_items

    def self.tokenize_string(raw_value)
      if raw_value.b.strip.empty?
        raise FormatError, "No output format specified. Valid formats: #{valid_names_list}."
      end

      unless raw_value.valid_encoding?
        raise FormatError, "Unknown output format #{raw_value.inspect}. Valid formats: #{valid_names_list}."
      end

      raw_value.split(',', -1).map do |part|
        token = part.strip.downcase
        if token.empty?
          raise FormatError, "Empty format name in '#{raw_value}'. Valid formats: #{valid_names_list}."
        end

        token
      end
    end
    private_class_method :tokenize_string

    def self.validate_token(token, allow_clear:, cli_hint:)
      if token == CLEAR_KEYWORD && !allow_clear
        raise FormatError,
          "Format 'clear' is only valid with -f/--format. Valid formats: #{valid_names_list}."
      end

      sym = token.to_sym
      return sym if BY_NAME.key?(sym)

      raise FormatError, unknown_format_message(token, cli_hint: cli_hint)
    end
    private_class_method :validate_token

    def self.unknown_format_message(token, cli_hint:)
      base = "Unknown output format '#{token}'. Valid formats: #{valid_names_list}."
      if cli_hint && token.start_with?('=')
        stripped = token.delete_prefix('=')
        suggested = stripped.empty? ? names.first.to_s : stripped
        if BY_NAME.key?(suggested.to_sym) || suggested == CLEAR_KEYWORD
          "#{base} Use '-f #{suggested}' or '--format=#{suggested}', not '-f#{token}'."
        else
          base
        end
      elsif /\s/.match?(token)
        "#{base} Separate multiple formats with commas."
      else
        base
      end
    end
    private_class_method :unknown_format_message

    def self.invalid_type_message(value)
      "Invalid output format #{value.inspect} (#{value.class}). " \
        "Expected a format name (String or Symbol); valid formats: #{valid_names_list}."
    end
    private_class_method :invalid_type_message
  end
end
