# frozen_string_literal: true

require 'English'

lib = File.expand_path('lib', __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'rock_books/version'

Gem::Specification.new do |spec|
  spec.name          = 'rock_books'
  spec.version       = RockBooks::VERSION
  spec.authors       = ['Keith Bennett']
  spec.email         = ['keithrbennett@gmail.com']

  spec.summary       = 'Very basic accounting package.'
  spec.description   = 'Extremely primitive accounting software.'
  spec.homepage      = 'https://github.com/keithrbennett/rock_books'
  spec.license       = 'Apache-2.0'
  spec.required_ruby_version = '>= 3.3'

  # Prevent pushing this gem to RubyGems.org. To allow pushes either set the 'allowed_push_host'
  # to allow pushing to a single host or delete this section to allow pushing to any host.
  # if spec.respond_to?(:metadata)
  #   spec.metadata['allowed_push_host'] = ': Set to 'http://mygemserver.com''
  # else
  #   raise 'RubyGems 2.0 or newer is required to protect against public gem pushes.'
  # end

  # Only git-tracked files are packaged, so untracked local files cannot leak into the gem.
  spec.files = Dir.chdir(__dir__) do
    tracked = `git ls-files -z`
    # Otherwise, outside a git checkout, this would build a gem with no files. Bundler evaluates
    # this gemspec too (the Gemfile's `gemspec`), so `bundle install` and `bundle exec` also need
    # a git checkout.
    raise '`git ls-files` failed; build the gem from a git checkout' unless $CHILD_STATUS.success?

    files = tracked.split("\x0").select do |f|
      (f.match?(%r{\A(lib|exe|assets)/}) && f != 'assets/doc-images/sample-index-html.png.sha256') ||
        f.match?(%r{\Asample_data/minimal/(rockbooks-inputs|receipts)/}) ||
        %w[LICENSE.txt README.md MANUAL.md REPORTS.md RELEASE_NOTES.md].include?(f)
    end
    raise 'git tracks none of the files to package; commit or add them before building' if files.empty?

    files
  end
  spec.bindir        = 'exe'
  spec.executables   = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }
  spec.require_paths = ['lib']

  spec.add_dependency 'amazing_print', '~> 3.0'
  spec.add_dependency 'bigdecimal', '~> 3.1'
  spec.add_dependency 'json', '>= 2.8', '< 4'
  spec.add_dependency 'kramdown', '~> 2.6'
  spec.add_dependency 'kramdown-parser-gfm', '~> 1.1'
  spec.add_dependency 'matrix', '~> 0.4.3'
  spec.add_dependency 'ostruct', '~> 0.6', '>= 0.6.3'
  spec.add_dependency 'prawn', '~> 2.5'
  spec.add_dependency 'pry', '~> 0.16'
  spec.add_dependency 'tty-progressbar', '~> 0.18', '>= 0.18.3'
  spec.metadata['rubygems_mfa_required'] = 'true'
end
