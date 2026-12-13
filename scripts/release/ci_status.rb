# frozen_string_literal: true

require_relative 'github_runs'

module RockBooks
  module Release
    # Shows the newest run of each workflow for HEAD's commit, and the logs of any failed jobs.
    # Exits with a nonzero status unless all of them finished and passed. Runs are listed by
    # event too, so that a later scheduled Security pass does not hide a failure of the push's.
    class CiStatus
      include GithubRuns

      PASSING = %w[success neutral skipped].freeze

      def call
        sha = run_command(%w[git rev-parse HEAD])
        puts "CI for #{run_command(['git', 'log', '-1', '--format=%h %s'])}"
        runs = runs_for_commit(sha).group_by { |run| run.values_at('workflowName', 'event') }
          .sort.map { |_key, group| newest_run(group) }
        if runs.empty?
          abort_with('No runs for this commit. It may not be pushed to main, or GitHub has not started ' \
                     'them yet.')
        end

        runs.each { |run| puts "  #{state(run).ljust(12)} #{name(run).ljust(30)} #{run['url']}" }
        not_passed = runs.reject { |run| PASSING.include?(state(run)) }
        not_passed.select { |run| run['status'] == 'completed' }.each { |run| show_failure_logs(run) }
        return if not_passed.empty?

        abort_with("Not passed: #{not_passed.map { |run| "#{name(run)}: #{state(run)}" }.join(', ')}")
      end

      private def name(run) = "#{run['workflowName']} (#{run['event']})"

      # The conclusion if the run is finished, otherwise the status (such as in_progress).
      private def state(run)
        run['status'] == 'completed' ? run['conclusion'].to_s : run['status'].to_s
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
