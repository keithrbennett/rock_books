# frozen_string_literal: true

# Activate a bigdecimal compatible with prawn's ttfunk dependency (~> 3.1) before requiring it.
# Without this, requiring bigdecimal here outside Bundler would activate the newest installed version
# (e.g. 4.x), and the later prawn/ttfunk activation would fail with Gem::ConflictError.
# If bigdecimal is already activated (always the case under Bundler, or a host program that loaded it),
# or no ~> 3.1 version is installed, whatever version `require` finds is used, so that the non-PDF parts
# of RockBooks still load with bigdecimal 4.x; only loading prawn would then fail.
# Under Bundler (as in the spec process) this block never runs, so it is excluded from coverage;
# the 'loading without Bundler' specs in spec/lib/rock_books/constants_spec.rb exercise it in child processes.
# simplecov:disable
unless Gem.loaded_specs['bigdecimal']
  begin
    gem 'bigdecimal', '~> 3.1'
  rescue Gem::LoadError
    # No compatible version installed; fall back to the default `require` behavior below.
  end
end
# simplecov:enable
require 'bigdecimal'

module RockBooks
  FORMAT_VERSION       = 1
  DEFAULT_INPUT_DIR    = './rockbooks-inputs'
  DEFAULT_OUTPUT_DIR   = './rockbooks-reports'
  DEFAULT_EXPORT_DIR   = './rockbooks-exports'
  DEFAULT_RECEIPT_DIR  = './receipts'
  DEFAULT_EXTRA_LINE_ENABLED = true
  SINGLE_ACCT_SUBDIR   = 'single-account'
  DATA_FILE_EXTENSIONS = %w[.json .yaml .yml].freeze
  ZERO                 = BigDecimal('0')

  # Coerces and validates a monetary input amount as a finite, whole-cent BigDecimal.
  # Rejects Floats, sub-cent precision, non-finite values, and non-plain strings.
  # Normalizes negative zero to ZERO.
  def self.normalize_exact_amount(value)
    require_relative 'errors/error'

    if value.is_a?(Float)
      raise Error, "Amount cannot be a Float (#{value.inspect}); use BigDecimal, Integer, or String."
    end

    decimal = case value
    when BigDecimal then value
    when Integer    then BigDecimal(value)
    when String
      unless PLAIN_DECIMAL_REGEX.match?(value)
        raise Error, "Invalid amount string #{value.inspect}."
      end

      BigDecimal(value)
    else
      raise Error, "Invalid amount #{value.inspect} (#{value.class})."
    end

    raise Error, "Amount must be finite: #{value.inspect}." unless decimal.finite?

    unless decimal.round(2) == decimal
      raise Error, "Amount '#{value}' has more than 2 decimal places."
    end

    decimal.zero? ? ZERO : decimal
  end

  # Validates a document text_file_name: basename only (no directory separators),
  # no control characters, not '.' or '..', and ending with '.txt'.
  def self.validate_text_file_name(name)
    require_relative 'errors/error'

    valid = name.is_a?(String) &&
      !name.empty? &&
      !%r{[/\\]}.match?(name) &&
      !/[[:cntrl:]]/.match?(name) &&
      name != '.' &&
      name != '..' &&
      name.end_with?('.txt') &&
      name.length > 4

    unless valid
      raise Error, "Invalid text_file_name #{name.inspect}: must be a basename ending in '.txt'."
    end

    name.dup.freeze
  end

  # Floats are converted via their shortest round-trip representation (0.1 -> "0.1"), which is needed
  # for amounts in older YAML dumps. A Float that already carries binary error (e.g. 0.1 + 0.2) keeps it
  # (0.30000000000000004); pass Strings, Integers, or BigDecimals for exact amounts.
  def self.to_decimal(value)
    decimal = case value
    when BigDecimal then value
    when Integer, String then BigDecimal(value)
    when Float then BigDecimal(value.to_s)
    else raise ArgumentError, "Cannot convert #{value.inspect} to BigDecimal"
    end
    raise ArgumentError, "Amount must be finite: #{value.inspect}" unless decimal.finite?

    decimal
  end

  # Plain decimal amount syntax accepted in journals, e.g. "123.45", "-495.00", "37.5", "12".
  # Excludes exponent ("1e100000"), underscore ("1_000"), and hexadecimal ("0x10") forms.
  PLAIN_DECIMAL_REGEX = /\A[-+]?\d+(\.\d+)?\z/

  # Formats a monetary amount exactly, with at least 2 decimal places,
  # e.g. BigDecimal('1234.5') -> "1234.50", BigDecimal('-0.10') -> "-0.10".
  # Amounts parsed from journals are always whole cents; any sub-cent digits are shown rather than rounded away.
  # Floats are rejected, since they may already carry binary artifacts (e.g. 0.1 + 0.2 == 0.30000000000000004).
  def self.format_amount(value)
    raise ArgumentError, "Cannot format Float amount #{value.inspect}; use BigDecimal" if value.is_a?(Float)

    decimal = to_decimal(value)
    integer_part, fraction_part = decimal.abs.to_s('F').split('.')
    sign = decimal.negative? ? '-' : ''
    "#{sign}#{integer_part}.#{fraction_part.ljust(2, '0')}"
  end

  def self.receipts_enabled?(run_options)
    !run_options.respond_to?(:do_receipts) || run_options.do_receipts != false
  end

  def self.data_file_path?(path)
    path = path.to_path if path.respond_to?(:to_path)
    path.is_a?(String) &&
      !path.include?("\0") &&
      File.file?(path) &&
      DATA_FILE_EXTENSIONS.include?(File.extname(path).b.downcase)
  end

  # Expands a leading '~' or '~user' segment without lexically collapsing '..'
  # segments that follow symlinks. Raises RockBooks::Error for an unknown user.
  def self.expand_tilde_prefix(path)
    return path unless path.start_with?('~')

    first, rest = path.split('/', 2)
    home = File.expand_path(first)
    rest ? File.join(home, rest) : home
  rescue ArgumentError => e
    require_relative 'errors/error'
    raise Error, "Invalid path '#{path}': #{e.message}."
  end

  # Resolves symlinks along the longest existing ancestor of `path` so that paths
  # not yet created (and `..` segments following symlinks) can be compared reliably
  # against existing files or directories.
  def self.canonical_path(path)
    path = path.to_path if path.respond_to?(:to_path)
    expanded = expand_tilde_prefix(path)
    current = expanded.start_with?('/') ? expanded : File.join(Dir.pwd, expanded)

    tail = []
    until File.exist?(current)
      parent = File.dirname(current)
      break if parent == current

      tail.unshift(File.basename(current))
      current = parent
    end

    resolved = File.exist?(current) ? File.realpath(current) : current
    tail.empty? ? resolved : File.expand_path(File.join(resolved, *tail))
  end

  # Returns true when `target_path` resolves to the same path or inode (including via
  # symlinks or hardlinks) as `existing_path`.
  def self.same_file_target?(target_path, existing_path)
    return true if canonical_path(target_path) == canonical_path(existing_path)

    File.exist?(target_path) && File.identical?(target_path, existing_path)
  end

  def self.safe_relative_path?(path)
    return false if path.nil? || path.empty? || /[[:cntrl:]]/.match?(path)
    return false if path.start_with?('/', '\\') || path.end_with?('/', '\\')
    return false if %r{\A[A-Za-z]:[/\\]}.match?(path)

    segments = path.split(%r{[/\\]})
    return false if segments.include?('..') || segments.last == '.'

    segments.any? { |seg| !seg.empty? && seg != '.' }
  end
end
