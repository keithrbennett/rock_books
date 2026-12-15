# frozen_string_literal: true

require 'open3'
require_relative 'github_runs'

module RockBooks
  module Release
    # Shows the newest run of each workflow for HEAD's commit, and the logs of any failed jobs.
    # Exits with a nonzero status unless all of them finished and passed. Runs are listed by
    # event too, so that a later scheduled Security pass does not hide a failure of the push's.
    #
    # If HEAD's commit has no runs, as when it is not pushed yet, it shows those of the newest
    # run's commit on the current branch or, if it has none, on main instead, but still exits
    # with a nonzero status.
    class CiStatus
      include GithubRuns

      PASSING = %w[success neutral skipped].freeze

      def call
        $stdout.sync = true # keeps the output in order with abort_with's, on stderr
        sha = run_command(%w[git rev-parse HEAD])
        puts "CI for #{describe(sha)}"
        runs = newest_runs(sha)
        head_has_runs = !runs.empty?
        sha, runs = fallback_runs unless head_has_runs

        show(runs)
        not_passed = runs.reject { |run| PASSING.include?(state(run)) }
        not_passed.select { |run| run['status'] == 'completed' }.each { |run| show_failure_logs(run) }

        problems = []
        problems << "Not passed: #{not_passed.map { |run| "#{name(run)}: #{state(run)}" }.join(', ')}" \
          unless not_passed.empty?
        problems << "HEAD's commit has no runs; these are for #{sha[0, 7]}." unless head_has_runs
        abort_with(problems.join("\n")) unless problems.empty?
      end

      # The newest run of each workflow and event, sorted by them.
      private def newest_runs(sha)
        runs_for_commit(sha).group_by { |run| run.values_at('workflowName', 'event') }
          .sort.map { |_key, group| newest_run(group) }
      end

      # The commit of the newest run on the current branch or, if it has none, on main, which the
      # workflows run for (a branch pushed only to a backup remote has no runs), and its runs. The
      # current branch comes first even if main has a newer run.
      private def fallback_runs
        puts "  No runs for this commit. Either it has not been pushed, GitHub has not started its\n  " \
             "runs yet, or it was never the head commit of a push to main, a pull request to\n  " \
             'main, or a workflow_dispatch, which is what the workflows run for.'
        # abbrev-ref gives "HEAD" for a detached HEAD.
        branches = [run_command(%w[git rev-parse --abbrev-ref HEAD]), 'main'].uniq - ['HEAD']
        # gh, like GitHub's API, lists the most recently created run first. That is the newest run
        # wanted here, unlike in newest_run, where a re-run must count as newer.
        branch, newest = branches.lazy.filter_map do |name|
          run = list_runs('--branch', name, '--limit', '1', '--json', 'headSha,startedAt').first
          [name, run] unless run.nil? || run['headSha'].to_s.empty?
        end.first
        abort_with("No runs for #{branches.join(' or ')} either.") unless newest

        sha = newest['headSha']
        # Its time, since a quiet branch's newest run may be old.
        puts "\nThe newest run on #{branch}, started #{newest['startedAt']}, is for this commit:",
          "CI for #{describe(sha)}"
        runs = newest_runs(sha)
        abort_with("gh lists no runs for #{sha[0, 7]}, though.") if runs.empty?
        [sha, runs]
      end

      # The commit's abbreviated ID and subject or, for a commit this clone does not have (not
      # fetched yet, say), its first 7 characters and a note saying so.
      private def describe(sha)
        out, _err, status = Open3.capture3('git', 'log', '-1', '--format=%h %s', sha)
        status.success? ? out.strip : "#{sha[0, 7]} (not in this clone)"
      end

      private def show(runs)
        name_width = runs.map { |run| name(run).length }.max
        state_width = runs.map { |run| state(run).length }.max
        runs.each do |run|
          puts "  #{state(run).ljust(state_width)}  #{name(run).ljust(name_width)}  #{run['url']}"
        end
      end

      private def name(run) = "#{run['workflowName']} (#{run['event']})"

      # The conclusion if the run is finished (gh gives a missing one as ""), otherwise the
      # status (such as in_progress).
      private def state(run)
        return run['status'].to_s unless run['status'] == 'completed'

        run['conclusion'].to_s.empty? ? 'unknown' : run['conclusion']
      end

      # gh fails if there are no logs, as for a cancelled run; that should not hide the summary.
      private def show_failure_logs(run)
        puts "\n#{name(run)} failed jobs' logs:"
        $stdout.flush
        Kernel.system('gh', 'run', 'view', run['databaseId'].to_s, '--log-failed')
      end
    end
  end
end
