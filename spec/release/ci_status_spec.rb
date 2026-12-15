# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../scripts/release/ci_status'

RSpec.describe RockBooks::Release::CiStatus do
  def run_data(id, conclusion, workflow: 'CI', event: 'push', status: 'completed', sha: 'abc123')
    { 'databaseId' => id, 'headSha' => sha, 'workflowName' => workflow, 'event' => event,
      'status' => status, 'conclusion' => conclusion, 'startedAt' => "2026-12-13T00:00:0#{id}Z",
      'url' => "https://example.com/#{id}" }
  end

  # HEAD is abc123, on the branch `branch`. runs are listed by commit; branch_runs, by branch, or
  # as branch_gh_output instead, if given. This clone has only the HEAD commit.
  def ci_status(runs, branch_runs: {}, branch: 'topic', branch_gh_output: nil)
    status = described_class.new
    allow(status).to receive(:run_command) do |cmd|
      case cmd
      in ['gh', 'run', 'list', '--branch', *] if branch_gh_output then branch_gh_output
      in ['gh', 'run', 'list', '--commit', sha, *] then JSON.generate(runs.select { _1['headSha'] == sha })
      in ['gh', 'run', 'list', '--branch', name, *] then JSON.generate(Array(branch_runs[name]))
      in [*, '--abbrev-ref', 'HEAD'] then branch
      else 'abc123'
      end
    end
    allow(Open3).to receive(:capture3).with('git', 'log', '-1', '--format=%h %s', anything) do |*cmd|
      subject = { 'abc123' => 'The HEAD commit' }[cmd.last]
      [subject ? "#{cmd.last[0, 7]} #{subject}\n" : '', '',
        instance_double(Process::Status, success?: !!subject)]
    end
    allow(Kernel).to receive(:system)
    capture_output(swallow_exit: true) { status.call }
  end

  it 'succeeds if the newest run of each workflow passed' do
    result, out, _err = ci_status([run_data(1, 'failure'), run_data(2, 'success'),
      run_data(3, 'success', workflow: 'Security')])
    expect(result).not_to be_a(SystemExit)
    expect(out).to start_with("CI for abc123 The HEAD commit\n")
    expect(out).to match(%r{success +CI \(push\) +https://example.com/2\n.*Security \(push\)})
    expect(out).not_to include('example.com/1')
  end

  it 'shows the logs of a failed run, and is not misled by a later one for another event' do
    result, _out, err = ci_status([run_data(1, 'failure', workflow: 'Security'),
      run_data(2, 'success', workflow: 'Security', event: 'schedule')])
    expect(result).to be_a(SystemExit)
    expect(err).to include('Not passed: Security (push): failure')
    expect(Kernel).to have_received(:system).with('gh', 'run', 'view', '1', '--log-failed')
  end

  it 'fails, without logs, if a run has not finished' do
    result, _out, err = ci_status([run_data(1, '', status: 'in_progress')])
    expect(result).to be_a(SystemExit)
    expect(err).to include('CI (push): in_progress')
    expect(Kernel).not_to have_received(:system)
  end

  it 'shows the column for a completed run with no conclusion as unknown' do
    result, out, err = ci_status([run_data(1, '')])
    expect(result).to be_a(SystemExit)
    expect(out).to match(/unknown +CI \(push\)/)
    expect(err).to include('CI (push): unknown')
  end

  it 'fails if neither the commit nor the branches have runs' do
    result, out, err = ci_status([])
    expect(result).to be_a(SystemExit)
    expect(out).to include('No runs for this commit')
    expect(err).to include('No runs for topic or main either.')
  end

  it "shows the runs of the newest run's commit on main, and fails, if HEAD's commit has none" do
    result, out, err = ci_status([run_data(1, 'success', sha: 'def456')],
      branch_runs: { 'main' => [{ 'headSha' => 'def456', 'startedAt' => '2026-12-13T00:00:01Z' }] })
    expect(result).to be_a(SystemExit)
    expect(out).to include('The newest run on main, started 2026-12-13T00:00:01Z, is for this commit:',
      'CI for def456 (not in this clone)')
    expect(out).to match(%r{success +CI \(push\) +https://example.com/1})
    expect(err).to include("HEAD's commit has no runs; these are for def456.")
    expect(err).not_to include('Not passed')
  end

  it "prefers the current branch's newest run to main's, even if main's is newer" do
    branch_runs = {
      'topic' => [{ 'headSha' => 'fed789', 'startedAt' => '2026-12-13T00:00:01Z' }],
      'main'  => [{ 'headSha' => 'def456', 'startedAt' => '2026-12-13T00:00:02Z' }],
    }
    _result, out, _err = ci_status([run_data(1, 'success', sha: 'fed789')], branch_runs:)
    expect(out).to include('The newest run on topic')
  end

  it 'looks only on main if HEAD is detached' do
    result, out, err = ci_status([], branch: 'HEAD')
    expect(result).to be_a(SystemExit)
    expect(out).to include('No runs for this commit')
    expect(err).to include('No runs for main either.')
  end

  it "fails if gh lists no runs for the newest run's commit" do
    result, _out, err = ci_status([],
      branch_runs: { 'main' => [{ 'headSha' => 'def456', 'startedAt' => '2026-12-13T00:00:01Z' }] })
    expect(result).to be_a(SystemExit)
    expect(err).to include('gh lists no runs for def456, though.')
  end

  # The list of HEAD's runs is empty, so that these reach the fallback.
  [['', "Could not parse gh's list of runs"],
    ['null', "gh's list of runs is not a list of runs: nil"],
    ['{}', "gh's list of runs is not a list of runs: {}"],
    ['["x"]', %(gh's list of runs is not a list of runs: ["x"])]].each do |output, message|
    it "fails with an error, not an exception, if gh lists a branch's runs as #{output.inspect}" do
      result, out, err = ci_status([], branch_gh_output: output)
      expect(result).to be_a(SystemExit)
      expect(out).to include('No runs for this commit')
      expect(err).to include("ERROR: #{message}")
    end
  end
end
