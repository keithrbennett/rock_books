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
  DEFAULT_INPUT_DIR   = './rockbooks-inputs'
  DEFAULT_OUTPUT_DIR  = './rockbooks-reports'
  DEFAULT_RECEIPT_DIR = './receipts'
  DEFAULT_EXTRA_LINE_ENABLED = true
  SINGLE_ACCT_SUBDIR  = 'single-account'
  ZERO                = BigDecimal('0')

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

  def self.safe_relative_path?(path)
    return false if path.nil? || path.empty? || /[[:cntrl:]]/.match?(path)
    return false if path.start_with?('/', '\\') || path.end_with?('/', '\\')
    return false if %r{\A[A-Za-z]:[/\\]}.match?(path)

    segments = path.split(%r{[/\\]})
    return false if segments.include?('..') || segments.last == '.'

    segments.any? { |seg| !seg.empty? && seg != '.' }
  end
end
