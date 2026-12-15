# frozen_string_literal: true

require 'json'
require 'time'
require_relative 'command_execution'

module RockBooks
  module Release
    # Lists GitHub Actions runs with the GitHub CLI, gh.
    module GithubRuns
      include CommandExecution

      RUN_FIELDS = 'databaseId,headSha,workflowName,status,conclusion,event,startedAt,url'

      def runs_for_commit(sha, *options)
        list_runs('--commit', sha, '--limit', '100', '--json', RUN_FIELDS, *options)
          .select { |run| run['headSha'] == sha }
      end

      # The runs `gh run list` gives for these options, parsed.
      def list_runs(*options)
        runs = JSON.parse(run_command(['gh', 'run', 'list', *options]))
        return runs if runs.is_a?(Array) && runs.all?(Hash)

        abort_with("gh's list of runs is not a list of runs: #{runs.inspect[0, 100]}")
      rescue JSON::ParserError => e
        abort_with("Could not parse gh's list of runs: #{e.message}")
      end

      # By startedAt, which a re-run advances (createdAt stays at the first attempt), then by
      # databaseId, so the choice does not depend on gh's order. An unreadable time aborts
      # rather than guessing, since misplacing a newer failed run could reuse an older pass.
      def newest_run(runs)
        runs.max_by { |run| [start_time(run), run['databaseId']] }
      end

      private def start_time(run)
        Time.iso8601(run['startedAt'].to_s)
      rescue ArgumentError
        abort_with("Run #{run['databaseId']} has an invalid startedAt, #{run['startedAt'].inspect}; " \
                   'cannot determine the newest run.')
      end
    end
  end
end
