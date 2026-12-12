# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'

module RockBooks
  # Checks that the directories named in the run options exist.
  module RunOptionsValidator
    # Raises RockBooks::Error, naming every missing directory, if any is missing.
    def self.validate(options)
      errors = []

      unless File.directory?(options.input_dir)
        errors << "Input directory '#{options.input_dir}' does not exist. "
      end

      if RockBooks.receipts_enabled?(options) && !File.directory?(options.receipt_dir)
        errors << "Receipts directory '#{options.receipt_dir}' does not exist. "
      end

      return if errors.empty?

      raise Error, <<~HEREDOC
        #{errors.join("\n")}

        Running this program assumes that you have:

        * an input directory containing documents with your accounting data.#{' '}
          The default directory for this is #{DEFAULT_INPUT_DIR} and can be overridden
          with the -i/--input_dir option.

        * Unless receipt handling is disabled with the --no-receipts option,
          a directory where receipts can or will be stored.
          The default directory for this is #{DEFAULT_RECEIPT_DIR} and can be overridden
          with the -r/--receipt_dir option.

      HEREDOC
    end
  end
end
