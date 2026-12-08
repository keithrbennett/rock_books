# frozen_string_literal: true

module RockBooks
  DEFAULT_INPUT_DIR   = './rockbooks-inputs'
  DEFAULT_OUTPUT_DIR  = './rockbooks-reports'
  DEFAULT_RECEIPT_DIR = './receipts'
  DEFAULT_EXTRA_LINE_ENABLED = true
  SINGLE_ACCT_SUBDIR  = 'single-account'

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
