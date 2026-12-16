# Releasing RockBooks

[[go to README](README.md)]

This is the checklist for releasing a new version of the gem. Scripts do the
mechanical edits, the checks, and the build. Tagging, pushing, and `gem push`
are deliberately manual.

You will need the [GitHub CLI](https://cli.github.com/), `gh`, logged in
(`gh auth status`) with read access to the repository's Actions, and write
access to start new runs.

## 1. Review

- [ ] `RELEASE_NOTES.md` lists every user-visible change under the
  `### vX.Y.Z (Unreleased)` heading, with migration notes for breaking ones.
- [ ] `README.md`, `MANUAL.md`, and `REPORTS.md` are current.
- [ ] The version in the unreleased heading is the right one. RockBooks follows
  [Semantic Versioning](https://semver.org/); while the major version is 0, a
  release with breaking changes increases the minor version. To release a
  different version, change the heading.
- [ ] Optionally, have an AI agent follow
  [dev/prompts/release-review-prompt.md](dev/prompts/release-review-prompt.md)
  to report what is left to do.

## 2. Set the version

```bash
VERSION=0.14.0   # the new version; later commands use it
bundle exec rake "release:bump[$VERSION]"
git --no-pager diff
```

`release:bump` sets the version in `lib/rock_books/version.rb` and changes the
release notes' `(Unreleased)` heading to `### vX.Y.Z (YYYY-MM-DD)`. It changes
nothing if the version is malformed, older than the current one, already
released, or not the unreleased heading's.

For a prerelease, such as `0.14.0.pre.1`, it leaves `### v0.14.0 (Unreleased)`
in place and adds the prerelease's heading below it. Before the final release,
move the prereleases' notes up under `### v0.14.0 (Unreleased)`.

The tracked sample reports use the placeholder version `x.y.z`, so they do not
need to be regenerated for a version bump alone. If report output changed
during development, run `bin/regenerate-sample-reports`; it also says if the
sample index page changed so that the screenshot in `README.md` and
`REPORTS.md` is out of date. Then run `bundle exec rake docs:screenshot` (see
[Related Tasks](#related-tasks)) and look at the new image.

## 3. Commit and push

```bash
PACKAGING=1 bundle exec rake test
git add -u
git commit -m "Release version $VERSION"
git push origin main
```

`PACKAGING=1` includes the specs that build and install the gem. Otherwise they
run only in CI.

## 4. Check and build

```bash
bin/pre-release-check
```

`bundle exec rake release:check` does the same. It stops at the first problem.
It checks that:

- there are no uncommitted changes, and `main` is checked out and in sync with
  `origin/main`
- the release notes have a finalized, nonempty section for the version (it warns
  if there are also unreleased notes)
- the README's help text matches the output of `rock_books --help`, except for
  the version, which is `x.y.z` in the README
- the sample reports show the `x.y.z` placeholder version
- the screenshot of the sample index page is of the current page, apart from
  the version
- the tag does not exist yet
- the newest runs of the `ci.yml` and `security.yml` workflows for this commit
  passed. It waits for a run in progress, and starts a new one if there is none
  or the newest one failed. To start new runs even if they passed, use
  `bin/pre-release-check --rerun-ci`.

The last check is not the same as `rake ci`, which judges the newest run for
each event (such as a push or the weekly schedule) separately. So `rake ci` can
still show a failed run that a newer, successful one has superseded for this
check.

It then confirms that nothing changed while it waited, builds
`pkg/release/rock_books-X.Y.Z.gem`, and prints the commit, the gem's SHA256, and
the commands for the steps below.

That file is the release artifact: do not rebuild it. (`rake build` writes to
`pkg/`, so it does not replace it.)

## 5. Smoke-test the gem

```bash
bundle exec rake release:smoke_test
```

This installs the gem in a temporary directory, where it can load only its
declared dependencies, and runs its executables: it checks the sample data,
writes the reports, and renders Markdown. It catches files and dependencies
missing from the gemspec. To test another gem file, use
`bundle exec rake "release:smoke_test[path/to/file.gem]"`.

## 6. Tag and publish

Copy these from the output of `bin/pre-release-check`, which fills in the
commit:

```bash
git tag -a "v$VERSION" -m "Version $VERSION" <commit>
git push origin "v$VERSION"
shasum -a 256 "pkg/release/rock_books-$VERSION.gem"   # compare with step 4's
gem push "pkg/release/rock_books-$VERSION.gem"
```

- [ ] Push `main` and the tag to any mirrors (such as GitLab and Bitbucket).
- [ ] Check that the version is listed at
  <https://rubygems.org/gems/rock_books>.
- [ ] Optionally, create a
  [GitHub release](https://github.com/keithrbennett/rock_books/releases/new)
  from the tag, with the version's section of the release notes. GitHub shows
  line breaks in release descriptions, so join each item's wrapped lines first.

## 7. Start the next version

Right after publishing a final (non-prerelease) version, bump `VERSION` to the
next patch prerelease (for example, `0.14.0` → `0.14.1.pre`) and add an
`(Unreleased)` heading to `RELEASE_NOTES.md`, so local development builds are
distinct from the released gem:

```bash
bundle exec rake release:start_next
git --no-pager diff
git add -u
git commit -m "Start development on 0.14.1.pre"
git push origin main
```

If the next release turns out to be a minor (or major) version instead of a
patch, simply change the `(Unreleased)` heading in `RELEASE_NOTES.md` before
running `release:bump`.

## If a Release Is Broken

Yank it with `gem yank rock_books -v X.Y.Z`, fix the problem, and release a new
patch version. Do not reuse the version number or move the tag.

## Related Tasks

- `bundle exec rake ci` shows the status of the GitHub Actions runs for the
  current commit, with the logs of any failed jobs. If the commit has no runs,
  as when it is not pushed yet, it shows those of the newest run's commit on
  the current branch or, if it has none, on `main`, and fails.
- `bundle exec rake docs:screenshot` retakes the screenshot of the sample index
  page (`assets/doc-images/sample-index-html.png`) if the page changed. It needs
  Chrome or Chromium (or set `CHROME` to its path) and ImageMagick. The page is
  pictured with `x.y.z` as its version, so a new version alone does not change
  it; `FORCE=1` retakes it anyway. The SHA256 of the page it pictured is in
  `sample-index-html.png.sha256`, which the pre-release check compares. Any
  change to the page's HTML counts, even one the image cannot show, such as in
  the collapsed lists; the retaken image is then usually unchanged, and only the
  `.sha256` file changes.
- `bundle exec rake security` checks the dependencies and Ruby for known
  vulnerabilities. The Security workflow also runs it weekly.

The scripts are in `scripts/release/` and `scripts/docs/`, and are not included
in the gem.
