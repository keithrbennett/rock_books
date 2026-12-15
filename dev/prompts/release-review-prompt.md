# Release Review

Report what still needs to be done to release RockBooks, based on the actual
state of the repository. This works before or after `rake release:bump`. It is
advisory, and covers what needs judgment; `bin/pre-release-check` does the
mechanical checks.

Do not edit files, change git state, build the gem, or run `release:bump`,
`release:check`, or `bin/pre-release-check`. Do not run the specs or RuboCop,
which CI runs.

## Steps

1. Read [RELEASING.md](../../RELEASING.md), the canonical checklist.
2. Determine the state: the latest commit, `git status`, the version in
   `lib/rock_books/version.rb`, the top headings in `RELEASE_NOTES.md`, and the
   previous release's tag (`git tag --sort=-v:refname`). The version has been
   bumped if the top heading is dated and its version is not tagged.
3. Compare the changes since the previous tag (`git --no-pager log --oneline
   <tag>..HEAD`, and the diffs of `lib/`, `exe/`, and the gemspec) with the
   release notes. List:
   - user-visible changes missing from the notes: commands, options, input
     formats, reports, error behavior, the Ruby API, dependencies, and supported
     Ruby versions
   - notes that do not match any actual change
   - breaking changes not described as such, or without migration notes
4. Check that the version number suits those changes: while the major version is
   0, breaking changes call for a new minor version.
5. Check `README.md`, `MANUAL.md`, and `REPORTS.md` against the changes:
   options, examples, and the help text (compare with
   `bundle exec exe/rock_books -h`). Also check the gemspec's
   `summary` and `description`.
6. Classify each untracked or modified file: commit, ignore, delete, or expected
   for the release.

## Output

Start with the latest commit, whether the version has been bumped, the previous
release, and the target version. Then give one checklist, with the items that
need attention first:

- `[ ]` needs action: the file, and what to do
- `[?]` needs the maintainer's decision: the question
- `[x]` verified: a few words of evidence

End with the remaining steps of `RELEASING.md`, in order.
