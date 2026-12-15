# README Review

Thoroughly review `README.md` ahead of a release. Check it against the actual
code and behavior, not just for how it reads, and report what should change.

Do not edit files in the repository or change git state. Write any files you
generate, including reports, to a temporary directory outside it.

## Context

- RockBooks is a Ruby gem: a command line, text file based, double entry
  accounting application for very small entities.
- `README.md` is shown both on GitHub and on RubyDoc, and is packaged in the
  gem. Its readers are mainly people deciding whether to use RockBooks, and new
  users getting started. They may know some bookkeeping but not Ruby, or the
  reverse.
- `MANUAL.md` covers usage and input files in detail, `REPORTS.md` covers the
  reports, and `RELEASE_NOTES.md` has the changes. The README should introduce
  and link to these, not duplicate them.
- `AGENTS.md` has the Markdown style rules (80 columns, with exceptions).

## What to Check

### 1. Accuracy

Verify every factual claim against the code, or by running it:

- **Help text:** compare the block with the output of
  `bundle exec exe/rock_books --help`. They should be identical, except that the
  README deliberately has `x.y.z` as the version.
- **Commands and options:** run each documented `rock_books` and `mkdown2pdf`
  example, or the closest equivalent, on a temporary copy of `sample_data`.
  Check the claims about `check`: that it reports all errors, with file names
  and line numbers, to standard error, with a nonzero exit code; that it ignores
  receipts; and when a receipts directory is needed.
- **`mkdown2pdf`:** check the claims about up-to-date outputs, output locations,
  the character set, and not needing external tools.
- **Files and directories:** default input, output, and receipt directories, the
  location of `index.html`, and what it links to.
- **Accounting behavior:** the description of the accounting period and the
  "Current Period Retained Earnings (Tentative)" line.
- **Limitations:** whether each item in "What RockBooks Is Not" is still true.
- **Other claims:** supported operating systems (compare with the CI workflows),
  the security statements (compare with `REPORTS.md`), the license, and the
  contributor setup steps.
- **Screenshot:** whether the sample home page image matches the page generated
  now.

### 2. Completeness

- Could a new user get from nothing to a first set of reports using the README
  and its links? Follow the steps literally and note where you get stuck.
- Are the requirements, such as the minimum Ruby version in
  `rock_books.gemspec`, stated?
- Are important features missing? Compare with the newest section of
  `RELEASE_NOTES.md` and the commands in `lib/rock_books/cmd_line/`.

### 3. Organization

- Does the opening quickly say what RockBooks is, who it is for, and why they
  would want it?
- Is the order right for a new reader? In particular, consider where
  installation and a quick start belong.
- Are the heading levels consistent and properly nested?
- Is anything duplicated, or better placed in `MANUAL.md` or `REPORTS.md`?

### 4. Writing

- Errors in grammar, spelling, punctuation, and product names (such as macOS and
  GitHub), and inconsistent terminology.
- Passages that are unclear, wordy, dated, or overstated.
- Preserve the author's voice. Do not propose rewording that is only a matter of
  taste.

### 5. Links and Formatting

- Check that every link, anchor, and image path works. Relative links must also
  make sense where the README is shown outside the repository; files not
  packaged in the gem need absolute URLs.
- Check that tables, lists, and code blocks render correctly on GitHub, that
  code blocks have suitable language tags, and that images have useful alt text.
- Check for lines over 80 columns that `AGENTS.md` does not exempt, and for
  stray whitespace.

## Output

Write the report to
`untracked/readme-review-<UTC date and time>-<your model name>.md`, for example
`untracked/readme-review-2026-12-13-1324-claude.md`. (`untracked/` is ignored by
git, and this is the one exception to not writing in the repository.)

Start with a verdict of a few sentences: is the README fit for release, and what
matters most? Then list the findings, most important first, grouped as:

1. **Must fix:** wrong, broken, or misleading
2. **Should fix:** a significant gap or source of confusion
3. **Optional:** polish

For each finding give the line number and quoted text, the problem, the evidence
(such as the command and its output, or the code's file and line), and the exact
replacement text. For a proposed reorganization, give an outline instead.

End with:

- questions that only the maintainer can answer
- what you verified and found correct, in brief
- what you could not verify, and why

Do not pad the report: if a section has no problems, say so. Report only
problems you have confirmed, or label them as unconfirmed.
