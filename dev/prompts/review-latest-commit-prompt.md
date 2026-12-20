# Review Latest Commit

Review the latest commit and any uncommitted changes.
Report only issues needing addressing.

Begin the report with the full hash and subject of the commit reviewed
(from `git log -1 --format='%H %s'`).

Evaluate whether the changes are:

- Correct and complete.
- As simple as practical.
- Consistent with the commit's intent.
- Accompanied by appropriate tests and documentation updates.

The commit message may describe an implementation strategy rather than the
underlying problem. Infer the intended outcome and assess whether a better
solution would be appropriate.

## Scope

- Report only issues introduced by the latest commit or uncommitted changes.
- Focus on substantive issues (for example: bugs, realistic user-error
    paths, broken public contracts, missing or ineffective tests, and
    ambiguous, misleading, or missing documentation). Lower-severity issues
    are welcome when they have real value (especially if cheap to fix), but
    skip contrived internal-API edge cases, language/stdlib pedantry, and
    micro-style nits.
- When the commit message or code comments indicate that a commit is part
  of a staged series, do not flag helpers explicitly noted as preparation
  for an upcoming step as dead code.

- Report issues in uncommitted changes separately from those in the commit.
- If the commit was amended (`git reflog` shows `commit (amend)`
  entries), an earlier version of it may already have been reviewed, and
  the amendments are likely fixes from that review. Find the latest
  earlier version whose content differs from `HEAD`'s: try
  `git diff HEAD@{1} HEAD`, and if that is empty (an amend that changed
  only the message, say), step back to `HEAD@{2}` and so on, using only
  reflog entries for this commit's versions. Review what changed since
  that version first and most closely, since fixes are where new defects
  are most likely. Several amends may have followed the last review, so
  a commit's earlier fixes may be outside that diff. The whole commit
  stays in scope: report issues anywhere in it, including ones present
  in earlier versions.
- Don't review or report on files that git ignores (check with
  `git check-ignore`), or on `agent-council-reports/` (agent-council's
  output, which may not be ignored). You may read ignored files for
  context, but they are local to this checkout, so judge the changes
  against tracked files.
- Do not report preexisting issues unless the changes introduce or worsen them.
- If the repository has a `REVIEW_NOTES.md`, don't report issues it
  records as accepted risks or non-issues, unless the changes make one
  worse or its reasoning no longer holds.
- You may suggest improvements to the commit message, particularly if the
  commit has not been pushed.

## Verification

Investigate thoroughly before reaching conclusions.

You are permitted and encouraged to inspect files, run Git commands, execute
relevant tests and linters, and reproduce suspected defects.

Several agents run this review at the same time on the same machine, so
keep your test runs light: where you can, run the tests relevant to the
change rather than the whole suite, and run them under one language
version or interpreter, not several. If you suspect a defect specific
to one version or interpreter, run only the relevant tests under it.

**DO NOT EDIT ANY CODE OR TRACKED FILES.**

Tests and linters that generate temporary files or coverage data are
permitted (builds are not); direct their output to your scratch
directory (`$TMPDIR`) where the tool allows it. Avoid unnecessary
modifications to the working tree.

For each issue, identify the affected file and location, explain the problem
and its impact, and propose a fix. Say how you verified it (for example, a
reproduction or a test run), or that it is unverified.
