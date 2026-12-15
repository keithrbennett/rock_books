# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/pre_release_check'

# Runs against a real git repository and its origin, in a temporary directory. Only gh and
# `gem build` are faked.
RSpec.describe RockBooks::Release::PreReleaseCheck do
  let(:tmp_dir) { Pathname.new(File.realpath(Dir.mktmpdir)) }
  let(:repo) { tmp_dir.join('repo') }
  let(:sample_report) { 'sample_data/minimal/rockbooks-reports/txt/balance_sheet.txt' }
  let(:sample_pdf) { 'sample_data/minimal/rockbooks-reports/pdf/balance_sheet.pdf' }
  let(:screenshot) { RockBooks::Docs::SampleIndexScreenshot }
  let(:readme) { "# Help\n\n```\n#{RockBooks::HELP_TEXT.strip.sub(RockBooks::VERSION, 'x.y.z')}\n```\n" }
  let(:head_sha) { git('rev-parse', 'HEAD') }
  # The responses to successive `gh run list` calls for each workflow; the last one repeats.
  let(:run_lists) do
    { 'ci.yml' => [[run_data(1)]], 'security.yml' => [[run_data(2)]] }
  end
  let(:started_workflows) { [] }
  let(:watched_runs) { [] }

  # Git sets variables such as GIT_INDEX_FILE for hooks. When the pre-commit hook runs these
  # specs, they would make the git commands here change this project's repository.
  around do |example|
    saved = ENV.to_h
    ENV.delete_if { |name, _value| name.start_with?('GIT_') }
    example.run
  ensure
    ENV.replace(saved)
  end

  before do
    git('init', '--quiet', '--bare', '--initial-branch=main', tmp_dir.join('origin.git').to_s, dir: tmp_dir)
    git('init', '--quiet', '--initial-branch=main', repo.to_s, dir: tmp_dir)
    git('remote', 'add', 'origin', tmp_dir.join('origin.git').to_s)
    write('.gitignore', "pkg/\n")
    write('lib/rock_books/version.rb', "VERSION = '0.14.0'\n")
    write('RELEASE_NOTES.md', "### v0.14.0 (2026-12-13)\n\n* A change\n\n### v0.13.0\n\n* Old\n")
    write('README.md', readme)
    write(sample_report, "by RockBooks version 0.14.0\n")
    write(sample_pdf, pdf_metadata('0.14.0'))
    write_index_page_and_screenshot
    commit_and_push
    fake_external_commands
  end

  after { tmp_dir.rmtree }

  def git(*args, dir: repo)
    out, status = Open3.capture2e('git', '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
      '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', *args, chdir: dir.to_s)
    raise "git #{args.join(' ')} failed: #{out}" unless status.success?

    out.strip
  end

  def write(path, content)
    repo.join(path).dirname.mkpath
    repo.join(path).write(content)
  end

  # Writes the sample index page, and an image and digest that are current for it. The image was
  # taken for an earlier version: a new version alone does not need a new screenshot.
  def write_index_page_and_screenshot
    write(screenshot::PAGE, "<p>by RockBooks version 0.13.0</p>\n")
    write(screenshot::IMAGE, "#{screenshot::PNG_SIGNATURE}image#{screenshot::PNG_END}")
    write(screenshot::DIGEST_FILE, "#{screenshot.new(root: repo).page_digest}\n")
    write(screenshot::PAGE, "<p>by RockBooks version 0.14.0</p>\n")
  end

  # As Prawn writes it.
  def pdf_metadata(version)
    "/RBCreator <feff#{"RockBooks v#{version} (url)".encode('UTF-16BE').unpack1('H*')}>\n"
  end

  def commit
    git('add', '-A')
    git('commit', '--quiet', '-m', 'Commit')
  end

  def commit_and_push
    commit
    git('push', '--quiet', 'origin', 'main')
  end

  def run_data(id, status: 'completed', conclusion: 'success', event: 'push', sha: head_sha,
    started_at: "2026-12-13T00:00:0#{id}Z")
    { 'databaseId' => id, 'headSha' => sha, 'status' => status, 'conclusion' => conclusion,
      'event' => event, 'startedAt' => started_at }
  end

  def fake_external_commands
    success = instance_double(Process::Status, success?: true)
    allow(Open3).to receive(:capture3).and_call_original
    allow(Open3).to receive(:capture3).with('gh', any_args) do |*cmd|
      if cmd[1, 2] == %w[run list]
        lists = run_lists.fetch(cmd[cmd.index('--workflow') + 1])
        [JSON.generate(lists.size > 1 ? lists.shift : lists.first), '', success]
      else
        started_workflows << cmd[3]
        ['', '', success]
      end
    end
    allow(Kernel).to receive(:system).with('gh', 'run', 'watch', any_args) do |*cmd|
      watched_runs << cmd[3]
      true
    end
    allow(Kernel).to receive(:system).with('gem', 'build', any_args) do |*cmd|
      File.write(cmd.last, 'gem bytes')
      true
    end
  end

  def check(**)
    script = described_class.new(root: repo, **)
    allow(script).to receive(:sleep)
    capture_output(swallow_exit: true) { script.call }
  end

  # Returns the error message after checking that the check failed without building the gem.
  def failed_check(**)
    result, _out, err = check(**)
    expect(result).to be_a(SystemExit)
    expect(repo.join('pkg')).not_to exist
    err
  end

  it 'builds the gem and prints the commands that finish the release' do
    _result, out, err = check

    sha256 = Digest::SHA256.hexdigest('gem bytes')
    expect(err).to be_empty
    expect(out).to include('The README screenshot is of the current sample index page',
      'Using successful ci.yml run 1', 'Using successful security.yml run 2',
      "Built from commit: #{head_sha}", "SHA256: #{sha256}",
      "git tag -a v0.14.0 -m 'Version 0.14.0' #{head_sha}", 'gem push pkg/release/rock_books-0.14.0.gem')
    expect(started_workflows + watched_runs).to be_empty
  end

  describe 'the local state' do
    it 'must have no uncommitted changes' do
      write('stray.txt', '')
      expect(failed_check).to include('Uncommitted changes')
    end

    it 'must have finalized release notes' do
      write('RELEASE_NOTES.md', "### v0.14.0 (Unreleased)\n\n* A change\n")
      commit_and_push
      expect(failed_check).to include("no finalized '### v0.14.0", 'release:bump[0.14.0]')
    end

    it 'must have a date in the release notes heading' do
      write('RELEASE_NOTES.md', "### v0.14.0\n\n* A change\n")
      commit_and_push
      expect(failed_check).to include("heading for v0.14.0 has no date. Change it to '### v0.14.0 (YYYY")
    end

    it 'must have release notes that are not empty' do
      write('RELEASE_NOTES.md', "### v0.14.0 (2026-12-13)\n\n### v0.13.0\n\n* Old\n")
      commit_and_push
      expect(failed_check).to include('section for v0.14.0 is empty')
    end

    it 'may have unreleased notes, with a warning' do
      write('RELEASE_NOTES.md',
        "### v0.15.0 (Unreleased)\n\n* New\n\n### v0.14.0 (2026-12-13)\n\n* A change\n")
      commit_and_push
      _result, out, err = check
      expect(err).to include('WARNING: RELEASE_NOTES.md has notes under')
      expect(out).to include('Gem built successfully')
    end

    {
      'an outdated option'  => ['--shell', '--old-shell'],
      'a missing last line' => [/^\* for pry commands.*\n/, ''],
      'an extra last line'  => [/\n```\n\z/, "\n* old\n```\n"],
      'a real version'      => ['x.y.z', RockBooks::VERSION],
    }.each do |description, (old, new)|
      it "must not have #{description} in the README's help text" do
        write('README.md', readme.sub(old, new))
        commit_and_push
        expect(failed_check).to include('The help text in README.md is not current')
      end
    end

    it 'must show the version in the sample reports' do
      write(sample_report, "by RockBooks version 0.13.0\n")
      commit_and_push
      expect(failed_check).to include('bin/regenerate-sample-reports')
    end

    it 'must show the version in the PDF sample reports' do
      write(sample_pdf, pdf_metadata('0.13.0'))
      commit_and_push
      expect(failed_check).to include("1 sample report(s) do not show version 0.14.0, such as #{sample_pdf}")
    end

    it 'must have readable PDF metadata in the sample reports' do
      write(sample_pdf, "/RBCreator <feff005>\n/RBCreator <feffd800>\n")
      commit_and_push
      expect(failed_check).to include("such as #{sample_pdf}")
    end

    it 'must show the version in every sample report' do
      write(sample_report, '')
      commit_and_push
      expect(failed_check).to include("such as #{sample_report}")
    end

    it 'must have a screenshot of the current sample index page' do
      write(screenshot::PAGE, "<p>by RockBooks version 0.14.0</p>\n<p>A new button</p>\n")
      commit_and_push
      expect(failed_check).to include("#{screenshot::IMAGE} is not of the current sample index page",
        'rake docs:screenshot')
    end

    it 'must have sample reports' do
      git('rm', '--quiet', '-r', 'sample_data')
      commit_and_push
      expect(failed_check).to include('No sample reports found')
    end

    it 'must be on main' do
      git('checkout', '--quiet', '-b', 'feature')
      expect(failed_check).to include('must be cut from the main branch')
    end

    it 'must not be ahead of origin' do
      write('new.txt', '')
      commit
      expect(failed_check).to include('ahead of origin')
    end

    it 'must not be behind origin' do
      write('new.txt', '')
      commit_and_push
      git('reset', '--quiet', '--hard', 'HEAD~1')
      expect(failed_check).to include('behind origin')
    end

    it 'must not have diverged from origin' do
      write('new.txt', '')
      commit_and_push
      git('reset', '--quiet', '--hard', 'HEAD~1')
      write('other.txt', '')
      commit
      expect(failed_check).to include('diverged from origin')
    end

    it 'must not have the release tag, here or on origin' do
      git('tag', 'v0.14.0')
      git('push', '--quiet', 'origin', 'v0.14.0')
      git('tag', '-d', 'v0.14.0')
      expect(failed_check).to include('Tag v0.14.0 already exists')
    end
  end

  describe 'the workflow runs' do
    it 'watches a run in progress, even if an older one passed' do
      run_lists['ci.yml'] = [[run_data(1), run_data(3, status: 'in_progress', conclusion: '')]]
      check
      expect(watched_runs).to eq(['3'])
      expect(started_workflows).to be_empty
    end

    it 'starts a new run if the newest one failed, even if an older one passed' do
      old = [run_data(1), run_data(3, conclusion: 'failure')]
      run_lists['ci.yml'] = [old, old, [run_data(4, event: 'workflow_dispatch', status: 'queued'), *old]]
      _result, out, _err = check
      expect(out).to include('The newest ci.yml run, 3, ended in "failure"')
      expect(started_workflows).to eq(['ci.yml'])
      expect(watched_runs).to eq(['4'])
    end

    it 'judges a run by when it was last started, as a re-run may be newer than a later run' do
      rerun = run_data(1, conclusion: 'failure', started_at: '2026-12-13T09:00:00Z')
      run_lists['ci.yml'] = [[run_data(3), rerun], [run_data(4, event: 'workflow_dispatch')]]
      _result, out, _err = check
      expect(out).to include('The newest ci.yml run, 1, ended in "failure"')
    end

    it 'starts new runs of both workflows with rerun_ci, even if they passed' do
      run_lists['ci.yml'] << [run_data(3, event: 'workflow_dispatch')]
      run_lists['security.yml'] << [run_data(4, event: 'workflow_dispatch')]
      check(rerun_ci: true)
      expect(started_workflows).to eq(%w[ci.yml security.yml])
      expect(watched_runs).to eq(%w[3 4])
    end

    it 'ignores runs for other commits' do
      run_lists['ci.yml'] = [[run_data(1, sha: 'other')], [run_data(3, event: 'workflow_dispatch')]]
      check
      expect(watched_runs).to eq(['3'])
    end

    it 'fails if a run that it watched failed' do
      run_lists['ci.yml'] = [[run_data(3, status: 'in_progress')]]
      allow(Kernel).to receive(:system).with('gh', 'run', 'watch', any_args).and_return(false)
      expect(failed_check).to include('Command failed: gh run watch 3')
    end

    it 'fails if a run that it started does not appear' do
      run_lists['ci.yml'] = [[]]
      expect(failed_check).to include('Timed out waiting for the new ci.yml run')
    end

    it 'fails if it cannot tell which run is newest' do
      run_lists['ci.yml'] = [[run_data(1), run_data(3, started_at: nil)]]
      expect(failed_check).to include('Run 3 has an invalid startedAt')
    end
  end

  describe 'changes while waiting for the workflows' do
    before { run_lists['ci.yml'] = [[run_data(1, status: 'in_progress')]] }

    def while_watching
      allow(Kernel).to receive(:system).with('gh', 'run', 'watch', any_args) do
        yield
        true
      end
    end

    it 'fails if the working tree changed' do
      while_watching { write('stray.txt', '') }
      expect(failed_check).to include('Uncommitted changes')
    end

    it 'fails if HEAD moved' do
      while_watching do
        write('new.txt', '')
        commit
      end
      expect(failed_check).to include('HEAD moved from')
    end

    it 'fails if origin/main moved' do
      while_watching do
        write('new.txt', '')
        commit_and_push
        git('reset', '--quiet', '--hard', 'HEAD~1')
      end
      expect(failed_check).to include('origin/main moved from')
    end

    it 'fails if the tag was created' do
      while_watching { git('tag', 'v0.14.0') }
      expect(failed_check).to include('Tag v0.14.0 already exists')
    end
  end

  describe '.rerun_ci_from_rake_args' do
    it 'accepts no argument or rerun_ci' do
      expect([[], [''], ['rerun_ci']].map { |args| described_class.rerun_ci_from_rake_args(args) })
        .to eq([false, false, true])
    end

    it 'rejects anything else' do
      result, _out, err = capture_output(swallow_exit: true) do
        described_class.rerun_ci_from_rake_args(['rerun-ci'])
      end
      expect(result).to be_a(SystemExit)
      expect(err).to include('Invalid arguments to release:check')
    end
  end

  it 'rejects unknown options on the command line' do
    executable = RockBooks::Release::ReleaseMetadata::ROOT.join('bin/pre-release-check').to_s
    _out, err, status = Open3.capture3(RbConfig.ruby, executable, '--bogus')
    expect(status.exitstatus).to eq(1)
    expect(err).to include('invalid option: --bogus', 'Usage: bin/pre-release-check')
  end
end
