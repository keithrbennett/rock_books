# frozen_string_literal: true

require_relative 'error'
require_relative 'multiple_errors'

module RockBooks
  # Accumulates RockBooks errors so that processing can continue past the first one
  # and all of them can be reported together.
  class ErrorCollector
    attr_reader :errors

    def initialize
      @errors = []
    end

    # Runs the block, recording a RockBooks::Error instead of letting it propagate.
    # Any other exception is a bug or an environment problem, and does propagate.
    # @return the block's value, or nil if there was an error
    def collect
      yield
    rescue Error => e
      add(e)
      nil
    end

    def add(error)
      errors.concat(error.errors)
    end

    # A sole error is raised as itself, so that callers can rescue its specific class.
    def raise_if_any
      return if errors.empty?

      raise errors.one? ? errors.first : MultipleErrors.new(errors)
    end
  end
end
