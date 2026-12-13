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
        json = run_command(['gh', 'run', 'list', '--commit', sha, '--limit', '100', '--json', RUN_FIELDS,
          *options])
        JSON.parse(json).select { |run| run['headSha'] == sha }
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
