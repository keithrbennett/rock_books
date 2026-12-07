# frozen_string_literal: true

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
  spec.homepage      = 'http://example.com'
  spec.license       = 'MIT'
  spec.required_ruby_version = '>= 3.3'

  # Prevent pushing this gem to RubyGems.org. To allow pushes either set the 'allowed_push_host'
  # to allow pushing to a single host or delete this section to allow pushing to any host.
  # if spec.respond_to?(:metadata)
  #   spec.metadata['allowed_push_host'] = ': Set to 'http://mygemserver.com''
  # else
  #   raise 'RubyGems 2.0 or newer is required to protect against public gem pushes.'
  # end

  spec.files = `git ls-files -z`.split("\x0").reject do |f|
    f.match(%r{^(test|spec|features)/})
  end
  spec.bindir        = 'exe'
  spec.executables   = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }
  spec.require_paths = ['lib']

  spec.add_dependency 'amazing_print', '>= 1.4.0', '< 2'
  spec.add_dependency 'kramdown', '~> 2.4'
  spec.add_dependency 'kramdown-parser-gfm', '~> 1.1'
  spec.add_dependency 'matrix', '>= 0.4.0', '< 1'
  spec.add_dependency 'os', '> 1.0.0', '< 2'
  spec.add_dependency 'ostruct', '>= 0.6'
  spec.add_dependency 'prawn', '>= 2.4.0', '< 3'
  spec.add_dependency 'pry', '>= 0.14.2', '< 2'
  spec.add_dependency 'tty-progressbar', '0.18.2', '< 2'

  spec.add_development_dependency 'bundler', '~> 4.0'
  spec.add_development_dependency 'rake', '> 13.0.6', '< 14'
  spec.add_development_dependency 'rspec', '>= 3.12.0', '< 4'
  spec.add_development_dependency 'simplecov'
  spec.metadata['rubygems_mfa_required'] = 'true'
end
