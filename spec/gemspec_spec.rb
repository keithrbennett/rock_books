# frozen_string_literal: true

# The gemspec packages only git-tracked files, so it must refuse to build when git cannot list
# them, rather than quietly producing a gem with no files.
require_relative 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

RSpec.describe 'rock_books.gemspec' do
  let(:project_root) { File.expand_path('..', __dir__) }
  let(:tmp_dir) { Dir.mktmpdir('rock_books-gemspec') }
  let(:gemspec) { File.join(tmp_dir, 'rock_books.gemspec') }

  around do |example|
    saved_env = ENV.to_h
    # Under a git hook (such as the pre-commit hook running the specs), git exports GIT_DIR,
    # GIT_INDEX_FILE, and others, which would point git in tmp_dir at this checkout; clear every
    # variable git treats as repository-local.
    `git rev-parse --local-env-vars`.split.each { |name| ENV.delete(name) }
    # Keep git from finding a repository above tmp_dir (such as a TMPDIR inside a checkout).
    ENV['GIT_CEILING_DIRECTORIES'] = File.dirname(tmp_dir)
    example.run
  ensure
    ENV.replace(saved_env)
    FileUtils.remove_entry(tmp_dir)
  end

  # A copy of the gemspec and the version file it requires, outside any checkout.
  before do
    FileUtils.cp(File.join(project_root, 'rock_books.gemspec'), gemspec)
    FileUtils.mkdir_p(File.join(tmp_dir, 'lib', 'rock_books'))
    FileUtils.cp(File.join(project_root, 'lib', 'rock_books', 'version.rb'),
      File.join(tmp_dir, 'lib', 'rock_books'))
  end

  def git(*args)
    _out, err, status = Open3.capture3('git', *args)
    expect(status).to be_success, err
  end

  # Gem::Specification.load reports the gemspec's exception as a warning and returns nil.
  def load_gemspec
    Gem::Specification.load(gemspec)
  end

  it 'fails to load outside a git checkout' do
    expect { expect(load_gemspec).to be_nil }
      .to output(/`git ls-files` failed; build the gem from a git checkout/).to_stderr_from_any_process
  end

  it 'fails to load when git tracks no files' do
    git('init', '-q', tmp_dir)

    expect { expect(load_gemspec).to be_nil }
      .to output(/git tracks none of the files to package; commit or add them before building/)
      .to_stderr_from_any_process
  end

  it 'fails to load when git tracks only files that are not packaged' do
    git('init', '-q', tmp_dir)
    File.write(File.join(tmp_dir, 'notes.txt'), "not packaged\n")
    git('-C', tmp_dir, 'add', 'notes.txt')

    expect { expect(load_gemspec).to be_nil }
      .to output(/git tracks none of the files to package/).to_stderr_from_any_process
  end

  it 'loads in this checkout, with the executables and library' do
    spec = Gem::Specification.load(File.join(project_root, 'rock_books.gemspec'))
    expect(spec.executables).to include('rock_books')
    expect(spec.files).to include('lib/rock_books.rb', 'README.md')
    expect(spec.files).not_to include(a_string_starting_with('spec/'))
    # The README's image, but not the digest the release check compares it by.
    expect(spec.files).to include('assets/doc-images/sample-index-html.png')
    expect(spec.files).not_to include('assets/doc-images/sample-index-html.png.sha256')

    json_dep = spec.runtime_dependencies.find { |dep| dep.name == 'json' }
    expect(json_dep).not_to be_nil
    expect(json_dep.requirement).not_to be_satisfied_by(Gem::Version.new('2.7.2'))
    expect(json_dep.requirement).to be_satisfied_by(Gem::Version.new('2.8.0'))
    expect(json_dep.requirement).to be_satisfied_by(Gem::Version.new('3.3.0'))
    expect(json_dep.requirement).not_to be_satisfied_by(Gem::Version.new('4.0.0'))
  end
end
