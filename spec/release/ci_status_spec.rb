# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../scripts/release/ci_status'

RSpec.describe RockBooks::Release::CiStatus do
  def run_data(id, conclusion, workflow: 'CI', event: 'push', status: 'completed')
    { 'databaseId' => id, 'headSha' => 'abc123', 'workflowName' => workflow, 'event' => event,
      'status' => status, 'conclusion' => conclusion, 'startedAt' => "2026-12-13T00:00:0#{id}Z",
      'url' => "https://example.com/#{id}" }
  end

  def ci_status(runs)
    status = described_class.new
    allow(status).to receive(:run_command) do |cmd|
      cmd.first == 'gh' ? JSON.generate(runs) : 'abc123'
    end
    allow(Kernel).to receive(:system)
    capture_output(swallow_exit: true) { status.call }
  end

  it 'succeeds if the newest run of each workflow passed' do
    result, out, _err = ci_status([run_data(1, 'failure'), run_data(2, 'success'),
      run_data(3, 'success', workflow: 'Security')])
    expect(result).not_to be_a(SystemExit)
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

  it 'fails if there are no runs' do
    result, _out, err = ci_status([])
    expect(result).to be_a(SystemExit)
    expect(err).to include('No runs for this commit')
  end
end
