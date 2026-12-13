# frozen_string_literal: true

require 'bundler/setup'
require 'simplecov'
SimpleCov.start do
  cover 'lib/**/*.rb'
end

require_relative '../lib/rock_books'
require_relative 'support/output_helpers'


RSpec.configure do |config|
  # Examples tagged :packaging build the gem and install it. They check the packaging rather than
  # the code, so they run only with PACKAGING=1, which CI sets. To rerun failed ones with
  # --only-failures, set it too; otherwise they are left out, and the run passes.
  config.filter_run_excluding :packaging unless ENV['PACKAGING'] == '1'

  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = '.rspec_status'

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.include TestOutputHelpers
end
