# frozen_string_literal: true

require_relative 'error'

module RockBooks
  # Reports two or more errors, found in the same run, as one.
  class MultipleErrors < Error
    attr_reader :errors

    def initialize(errors)
      @errors = errors.dup.freeze
      super("#{errors.size} errors found:\n\n#{errors.map { |error| "* #{error.message}" }.join("\n")}")
    end
  end
end
