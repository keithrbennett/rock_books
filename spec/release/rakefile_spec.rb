# frozen_string_literal: true

require 'rake'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_metadata'

RSpec.describe 'Rakefile' do
  let(:tasks) do
    Rake.with_application do |_app|
      load RockBooks::Release::ReleaseMetadata::ROOT.join('Rakefile').to_s
    end.tasks.map(&:name)
  end

  it 'defines the release tasks' do
    expect(tasks).to include('build', 'install', 'ci', 'release:bump', 'release:check', 'release:smoke_test',
      'release:start_next', 'docs:screenshot', 'security', 'security:bundler_audit', 'security:ruby_audit')
  end

  it "does not define Bundler's release task, which publishes without the checks" do
    expect(tasks).not_to include('release')
  end
end
