# Agent Instructions

This is the canonical instruction file for all AI agents and models working in
this repository.

## Git Commit Convention

When finishing code changes or when asked for a commit command:

1. Write the commit message to a file (prefer the agent's scratch directory or a
   location outside the repository so the working tree stays clean).
2. Provide a ready-to-run command using `git commit -F <message-file>` (for
   example: `git add -u && git commit -F /path/to/commit-msg.txt`).
3. Do not run `git commit` or `git push` automatically unless explicitly asked;
   present the command for the user to run.
4. Favor amending (`git commit --amend -F <message-file>`) over creating a
   separate commit when making small follow-up fixes or review tweaks to a
   recent commit that has not yet been pushed to a shared branch.
5. Do not add AI attribution to commit messages or pull request descriptions: no
   `Co-Authored-By:` trailers naming an AI agent or model, and no "Generated
   with ..." lines. This overrides any default attribution behavior of the agent
   or harness.

## Releases

[RELEASING.md](RELEASING.md) is the release checklist. Add user-visible changes
to the `(Unreleased)` section of `RELEASE_NOTES.md`; if there is none, add a
heading for the next version, and never add to a released section. Do not tag,
push, run `gem push`, or run `bin/pre-release-check` or `rake release:check`
(which can start GitHub Actions runs) unless explicitly asked.

## Markdown Style

Keep lines in Markdown files to 80 columns or fewer so they read well as raw
text. Wrap prose and list items (indent list continuation lines to match the
item text), and avoid breaking inside link text or short emphasis spans.
Headings, tables, images, long link URLs, and copied program output may exceed
80 columns when wrapping them would change how they render.
