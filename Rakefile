# frozen_string_literal: true

# Only build and install: bundler/gem_tasks would also define `release`, which tags, pushes, and
# publishes without the checks in RELEASING.md.
require 'bundler/gem_helper'
require 'rspec/core/rake_task'
require_relative 'scripts/docs/sample_index_screenshot'
require_relative 'scripts/release/ci_status'
require_relative 'scripts/release/pre_release_check'
require_relative 'scripts/release/release_bump'
require_relative 'scripts/release/release_smoke_test'
require_relative 'scripts/release/release_start_next'

gem_helper = Bundler::GemHelper.new(__dir__)

desc 'Build the gem into pkg/ (for a release, use bin/pre-release-check instead)'
task :build do
  gem_helper.build_gem
end

desc 'Build and install the gem locally'
task :install do
  gem_helper.install_gem
end

RSpec::Core::RakeTask.new(:spec)

begin
  require 'rubocop/rake_task'
  RuboCop::RakeTask.new
rescue LoadError
  task :rubocop do
    abort 'RuboCop is not installed. Add it to your bundle and run `bundle install`.'
  end
end

desc 'Run RuboCop and the specs (PACKAGING=1 includes those that build and install the gem)'
task test: %i[rubocop spec]

task default: :spec

namespace :release do
  desc 'Set the version and finalize the unreleased heading in RELEASE_NOTES.md'
  task :bump, [:version] do |_task, args|
    RockBooks::Release::ReleaseBump.new(args[:version]).call
  end

  desc 'Bump VERSION to the next patch .pre and add an (Unreleased) heading to RELEASE_NOTES.md'
  task :start_next do
    RockBooks::Release::ReleaseStartNext.new.call
  end

  desc 'Check that main is ready to release and build the gem (same as bin/pre-release-check); ' \
    'pass rerun_ci to force new CI runs'
  task :check, [:rerun_ci] do |_task, args|
    rerun_ci = RockBooks::Release::PreReleaseCheck.rerun_ci_from_rake_args(args.to_a)
    RockBooks::Release::PreReleaseCheck.new(rerun_ci: rerun_ci).call
  end

  desc 'Install the built release gem into a temporary gem directory and run its executables'
  task :smoke_test, [:gem_file] do |_task, args|
    RockBooks::Release::ReleaseSmokeTest.new(args[:gem_file]).call
  end
end

desc "Show the GitHub Actions status of HEAD's commit (or, if it has no runs, of the newest run's " \
     'commit on its branch, else on main), with the logs of any failed jobs'
task :ci do
  RockBooks::Release::CiStatus.new.call
end

namespace :docs do
  desc 'Retake the screenshot of the sample index page in the README if the page changed (FORCE=1: always)'
  task :screenshot do
    RockBooks::Docs::SampleIndexScreenshot.new.call(force: ENV['FORCE'] == '1')
  end
end

namespace :security do
  desc 'Audit dependencies for known vulnerabilities'
  task :bundler_audit do
    sh 'bundle exec bundle-audit check --update'
  end

  desc 'Audit Ruby and RubyGems for known vulnerabilities'
  task :ruby_audit do
    sh 'bundle exec ruby-audit check'
  end
end

desc 'Run all security audits, even if the first one fails'
task :security do
  failed = %w[security:bundler_audit security:ruby_audit].reject do |name|
    Rake::Task[name].invoke
    true
  rescue RuntimeError => e
    warn e.message
    false
  end
  abort "Failed: #{failed.join(', ')}" if failed.any?
end
