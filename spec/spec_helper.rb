# frozen_string_literal: true

require 'bundler/setup'
require 'simplecov'
SimpleCov.start do
  cover 'lib/**/*.rb'
end

require_relative '../lib/rock_books'
require_relative 'support/output_helpers'


RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = '.rspec_status'

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.include TestOutputHelpers
end
