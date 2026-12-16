# frozen_string_literal: true

require 'digest'
require 'fileutils'
require_relative 'github_runs'
require_relative '../docs/sample_index_screenshot'
require_relative 'release_metadata'
require_relative '../../lib/rock_books/cmd_line/help_text'

module RockBooks
  module Release
    # Checks that main is ready to release, builds the gem once, and prints the commands that
    # finish the release. It never tags, pushes, or publishes. See RELEASING.md.
    class PreReleaseCheck
      include GithubRuns

      WORKFLOWS = %w[ci.yml security.yml].freeze
      SAMPLE_REPORTS = 'sample_data/minimal/rockbooks-reports/**/*.{html,pdf,txt}'
      SAMPLE_REPORT_VERSION = 'x.y.z'
      POLL_ATTEMPTS = 100
      POLL_INTERVAL = 3

      # Maps the arguments of `rake "release:check[rerun_ci]"` to rerun_ci, rejecting typos
      # instead of silently running without fresh CI runs.
      def self.rerun_ci_from_rake_args(args)
        return false if args.empty? || args == ['']
        return true if args == ['rerun_ci']

        abort("ERROR: Invalid arguments to release:check: #{args.inspect} " \
              "(expected 'rerun_ci' or no argument)")
      end

      def initialize(rerun_ci: false, root: ReleaseMetadata::ROOT)
        @rerun_ci = rerun_ci
        @root = root
      end

      def call
        $stdout.sync = true
        Dir.chdir(@root) do
          verify_git_clean!
          puts '✓ Git working tree is clean'

          @version = fetch_version
          @tag = "v#{@version}"
          puts "✓ Preparing release for version #{@version}"

          verify_release_notes!
          puts "✓ Release notes found for #{@tag}"

          verify_readme_help_text!
          puts '✓ README.md has the current help text'

          verify_sample_reports!
          puts "✓ The sample reports show placeholder version #{SAMPLE_REPORT_VERSION}"

          verify_screenshot!
          puts '✓ The README screenshot is of the current sample index page'

          verify_branch!
          puts '✓ On main branch'

          verify_sync!
          puts '✓ Local branch is in sync with origin/main'

          verify_tag_new!
          puts "✓ Tag #{@tag} does not yet exist"

          WORKFLOWS.each { |workflow| verify_workflow_passed!(workflow) }
          puts '✓ GitHub Actions workflows passed'

          verify_unchanged!
          build_gem!
          puts '✓ Gem built successfully'
          print_next_steps
        end
      end

      private def verify_git_clean!
        return if run_command(%w[git status --porcelain]).empty?

        abort_with('Uncommitted changes present. Commit or stash them, then run this again.')
      end

      private def fetch_version
        version = ReleaseMetadata.version_from(read(ReleaseMetadata::VERSION_FILE))
        return version if version && ReleaseMetadata.valid_version?(version)

        abort_with("#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment")
      end

      private def verify_release_notes!
        notes = read(ReleaseMetadata::NOTES_FILE)
        unless ReleaseMetadata.release_heading?(notes, @version)
          # release:bump would reject an undated heading's version as already released.
          if ReleaseMetadata.latest_released_version(notes) == Gem::Version.new(@version)
            abort_with("The RELEASE_NOTES.md heading for #{@tag} has no date. Change it to " \
                       "'### #{@tag} (YYYY-MM-DD)', then commit and push.")
          end
          abort_with("RELEASE_NOTES.md has no finalized '### #{@tag} (YYYY-MM-DD)' heading. Run " \
                     "`bundle exec rake \"release:bump[#{@version}]\"` (or the version you want to " \
                     'release), then commit and push.')
        end
        unless ReleaseMetadata.release_section_content?(notes, @version)
          abort_with("The RELEASE_NOTES.md section for #{@tag} is empty (subheadings, comments, and " \
                     'empty list items do not count). Add notes, or combine those of its prereleases.')
        end
        return unless ReleaseMetadata.unreleased_content?(notes)

        warn "WARNING: RELEASE_NOTES.md has notes under an '(Unreleased)' heading; " \
             "check whether they belong in #{@tag}."
      end

      # The README has the output of `rock_books --help` in a code block, with a placeholder for
      # the version so that it does not change with every release.
      private def verify_readme_help_text!
        help_text = HELP_TEXT.strip.sub("version #{VERSION} at", 'version x.y.z at')
        return if read('README.md').include?("\n#{help_text}\n```")

        abort_with('The help text in README.md is not current. Replace it with the output of ' \
                   '`bundle exec exe/rock_books --help`, with x.y.z as the version, then commit and push.')
      end

      private def verify_sample_reports!
        reports = Dir.glob(SAMPLE_REPORTS)
        abort_with("No sample reports found in #{SAMPLE_REPORTS}") if reports.empty?

        outdated = reports.reject { |file| report_versions(file).uniq == [SAMPLE_REPORT_VERSION] }
        return if outdated.empty?

        abort_with("#{outdated.size} sample report(s) do not show version #{SAMPLE_REPORT_VERSION}, " \
                   "such as #{outdated.min}. Run bin/regenerate-sample-reports, then commit and push.")
      end

      private def verify_screenshot!
        return if Docs::SampleIndexScreenshot.new(root: @root).current?

        abort_with("#{Docs::SampleIndexScreenshot::IMAGE} is not of the current sample index page. Run " \
                   '`bundle exec rake docs:screenshot`, look at the image, then commit and push.')
      end

      # A PDF's text is compressed, but its metadata is not: RBCreator is in hexadecimal UTF-16.
      private def report_versions(file)
        text = File.binread(file)
        if File.extname(file) == '.pdf'
          creators = text.scan(%r{/RBCreator <feff(\h+)>}i).flatten.map do |hex|
            [hex].pack('H*').force_encoding('UTF-16BE').encode('UTF-8', invalid: :replace, undef: :replace)
          end
          text = creators.join("\n")
        end
        text.scan(/RockBooks (?:version |v)(x\.y\.z(?!\w)|\d(?:[\w.]*\w)?)/).flatten
      end

      private def verify_branch!
        return if run_command(%w[git rev-parse --abbrev-ref HEAD]) == 'main'

        abort_with('Releases must be cut from the main branch.')
      end

      private def verify_sync!
        run_command(%w[git fetch origin --tags])
        @head_sha = run_command(%w[git rev-parse HEAD])
        remote = run_command(%w[git rev-parse origin/main])
        return if @head_sha == remote

        case run_command(%w[git merge-base HEAD origin/main])
        when @head_sha then abort_with('Local main is behind origin. Pull before releasing.')
        when remote then abort_with('Local main is ahead of origin. Push before releasing.')
        else abort_with('Local main has diverged from origin. Reconcile before releasing.')
        end
      end

      private def verify_tag_new!
        return if run_command(['git', 'tag', '-l', @tag]).empty?

        abort_with("Tag #{@tag} already exists. Bump the version before releasing.")
      end

      private def verify_workflow_passed!(workflow)
        runs = workflow_runs(workflow)
        newest = newest_run(runs) unless @rerun_ci
        if newest
          id = newest['databaseId']
          return watch_run(workflow, id) unless newest['status'] == 'completed'
          return puts("Using successful #{workflow} run #{id}.") if newest['conclusion'] == 'success'

          puts "The newest #{workflow} run, #{id}, ended in #{newest['conclusion'].inspect} " \
               "(see `gh run view #{id} --log-failed`)."
        end

        puts "Starting a new #{workflow} run..."
        run_command(['gh', 'workflow', 'run', workflow, '--ref', 'main'])
        watch_run(workflow, find_started_run_id(workflow, runs.map { |run| run['databaseId'] }))
      end

      private def workflow_runs(workflow)
        runs_for_commit(@head_sha, '--workflow', workflow, '--branch', 'main')
      end

      private def watch_run(workflow, id)
        puts "Watching #{workflow} run #{id}..."
        run_interactive(['gh', 'run', 'watch', id.to_s, '--exit-status'])
      end

      # `gh workflow run` does not give the new run's ID, so this waits for it to be listed.
      private def find_started_run_id(workflow, existing_ids)
        POLL_ATTEMPTS.times do |attempt|
          sleep POLL_INTERVAL unless attempt.zero?
          started = workflow_runs(workflow).find do |run|
            run['event'] == 'workflow_dispatch' && !existing_ids.include?(run['databaseId'])
          end
          return started['databaseId'] if started
        end
        abort_with("Timed out waiting for the new #{workflow} run to appear for #{@head_sha}.")
      end

      # Waiting for the workflows can take minutes, in which any of these could have changed.
      private def verify_unchanged!
        verify_git_clean!
        run_command(%w[git fetch origin --tags])
        %w[HEAD origin/main].each do |ref|
          sha = run_command(['git', 'rev-parse', ref])
          next if sha == @head_sha

          abort_with("#{ref} moved from #{@head_sha} to #{sha} during the checks. Run this again.")
        end
        verify_tag_new!
      end

      private def build_gem!
        @gem_path = ReleaseMetadata.release_gem_path(@version).to_s
        FileUtils.mkdir_p(File.dirname(@gem_path))
        FileUtils.rm_f(@gem_path)
        run_interactive(['gem', 'build', 'rock_books.gemspec', '--output', @gem_path])
        abort_with("#{@gem_path} was not built.") unless File.file?(@gem_path)
      end

      private def print_next_steps
        puts <<~TEXT

          #{@gem_path} is the release artifact; do not rebuild it.

            Built from commit: #{@head_sha}
            SHA256: #{Digest::SHA256.file(@gem_path).hexdigest}

          To finish the release, run (see RELEASING.md):

            bundle exec rake release:smoke_test
            git tag -a #{@tag} -m 'Version #{@version}' #{@head_sha}
            git push origin #{@tag}
            shasum -a 256 #{@gem_path}
            gem push #{@gem_path}
        TEXT
      end

      private def read(path) = File.read(path, encoding: 'UTF-8')
    end
  end
end
