# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'

module RockBooks
  # Checks that the input path and (when used) receipts directory named in the run options exist.
  module RunOptionsValidator
    # Raises RockBooks::Error, naming every missing or invalid path, if validation fails.
    # @param uses_receipts whether the command to be run uses the receipts directory
    def self.validate(options, uses_receipts: true)
      errors = []

      input_error = validate_input_path(options.input_dir)
      errors << input_error if input_error

      if uses_receipts && RockBooks.receipts_enabled?(options) && !File.directory?(options.receipt_dir)
        errors << "Receipts directory '#{options.receipt_dir}' does not exist."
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

        * an input directory of .txt documents, or a .json/.yaml/.yml input file,
          containing your accounting data. The default path is #{DEFAULT_INPUT_DIR}
          and can be overridden with the -i/--input option.

      HEREDOC

      raise Error, uses_receipts ? message + receipts_help : message
    end

    def self.validate_input_path(path)
      path = path.to_path if path.respond_to?(:to_path)
      unless path.is_a?(String) && !path.b.strip.empty?
        return "Input path #{path.inspect} must be a non-empty String."
      end
      return "Input path #{path.inspect} contains a null byte." if path.include?("\0")
      return nil if File.directory?(path) || RockBooks.data_file_path?(path)

      if File.file?(path)
        "Input file '#{path}' must be a .json, .yaml, or .yml file, or pass a directory of .txt files."
      elsif File.exist?(path)
        "Input path '#{path}' must be a directory of .txt files or a .json, .yaml, or .yml file."
      else
        "Input path '#{path}' does not exist."
      end
    end
  end
end
