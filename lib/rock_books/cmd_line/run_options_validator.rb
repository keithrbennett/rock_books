# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'

module RockBooks
  # Checks that the directories named in the run options exist.
  module RunOptionsValidator
    # Raises RockBooks::Error, naming every missing directory, if any is missing.
    # @param uses_receipts whether the command to be run uses the receipts directory
    def self.validate(options, uses_receipts: true)
      errors = []

      unless File.directory?(options.input_dir)
        errors << "Input directory '#{options.input_dir}' does not exist. "
      end

      if uses_receipts && RockBooks.receipts_enabled?(options) && !File.directory?(options.receipt_dir)
        errors << "Receipts directory '#{options.receipt_dir}' does not exist. "
      end

      return if errors.empty?

      receipts_help = <<~HEREDOC
        * Unless receipt handling is disabled with the --no-receipts option,
          a directory where receipts can or will be stored.
          The default directory for this is #{DEFAULT_RECEIPT_DIR} and can be overridden
          with the -r/--receipt_dir option.

      HEREDOC

      message = <<~HEREDOC
        #{errors.join("\n")}

        Running this program assumes that you have:

        * an input directory containing documents with your accounting data.#{' '}
          The default directory for this is #{DEFAULT_INPUT_DIR} and can be overridden
          with the -i/--input_dir option.

      HEREDOC

      raise Error, uses_receipts ? message + receipts_help : message
    end
  end
end
