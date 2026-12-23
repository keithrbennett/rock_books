# Release Notes

[[go to README](README.md)]

### v0.14.0 (Unreleased)

This release lets you choose which report output formats to write (`html`,
`pdf`, `txt`, `json`, `yaml`), changes the default to HTML only, adds
canonical JSON and YAML input/export support (`-i`/`--input` and
`export_data`/`exp`), and refactors the document models and parsers.

If you use RockBooks only from the command line, you can skip Breaking Changes:
Ruby API below.

#### New Features

* **Selectable output formats (`-f` / `--format`):** choose any combination of
  `html`, `pdf`, `txt`, `json`, and `yaml` using comma-separated lists and/or
  repeated switches (e.g. `rock_books -f html,pdf,json w`). `json` and `yaml`
  write `<output_dir>/json/reports.json` and `<output_dir>/yaml/reports.yaml`
  (`"content": "results"`), linked from `html/index.html` when `html` is also
  selected. Selections are processed left to right from `ROCKBOOKS_OPTIONS` and
  the command line; `clear` empties the selection at that point (e.g.
  `--format clear,json`).
* **Interactive shell `w` format arguments:** `w` accepts one or more formats
  that replace the startup selection for that call only, e.g. `w :pdf`,
  `w 'html,pdf'`, or `w :pdf, :txt`. Plain `w` uses the startup selection again.
* **HTML index page links:** `html/index.html` is written only when `html` is
  selected, and links only to the other formats written in that run.
* **Custom report version:** `ReportContext.new` and `BookSetReporter.new`
  accept an optional `version:` keyword argument (defaulting to
  `RockBooks::VERSION`), and `ReportContext` exposes `version`.
* **`IndexHtmlPage.new`:** accepts an optional `formats:` keyword argument
  (defaulting to `[]`) controlling the "other formats" links on `index.html`.
* **Canonical JSON and YAML input serialization:** `BookSet#to_h`, `#to_json`,
  and `#to_yaml` (backed by `RockBooks::Serialization::Serializer`) serialize a
  `BookSet` with `rockbooks_format_version: 1` in fixed key order, supporting
  `content: 'documents'` (full document structure with `text_file_name` and
  `items` including comments/blank lines) and `content: 'data'` (pure
  accounting data only). YAML output (including `YAML.dump(book_set)`) contains
  no Ruby tags and loads with bare `YAML.safe_load`.
* **Canonical JSON and YAML input loader:**
  `RockBooks::Serialization::DataLoader` (`from_file`, `from_json`,
  `from_yaml`, `from_hash`) loads and validates `BookSet` models from both
  `'documents'` and `'data'` input files, collecting all validation errors with
  JSON-path locations via `ErrorCollector`.
* **Canonical plain-text writer:** `RockBooks::Text::Writer`
  (`format_chart_of_accounts`, `format_journal`, `write_book_set`) regenerates
  `.txt` input files from a `BookSet` (or individual documents) with full
  `YYYY-MM-DD` dates, lowercase account type words, one-account short form for
  single-line regular entries, verbatim `TextBlock` comments/spacing, and
  optional readable `default_spacing: true` for documents with no `TextBlock`s.
* **`export_data` (`exp`) command (CLI and interactive shell):** export a book
  set's canonical inputs as `json`, `yaml`, or regenerated `txt` files (e.g.
  `rock_books exp json`, `rock_books --content data exp yaml books.yaml`,
  `rock_books exp json -` for stdout, or
  `rock_books --default_spacing true exp txt`). Exports default to
  `./rockbooks-exports/` (keeping `./rockbooks-reports/` for reports), do not
  require a receipts directory, refuse to overwrite `-i`, and accept `content:`
  / `default_spacing:` keyword options in the interactive shell.
* **Canonical JSON and YAML input files via `-i` / `--input`:** `-i` /
  `--input` and `BookSetLoader.load` now accept either a directory of `.txt`
  files (as before) or a single `.json`, `.yaml`, or `.yml` file in canonical
  `'documents'` or `'data'` format.
* **Canonical `"content": "results"` JSON/YAML serializer:**
  `RockBooks::Serialization::ResultsSerializer` (`to_h`, `to_json`, `to_yaml`,
  `from_run`, `run_to_json`, `run_to_yaml`) serializes pure `"data"` inputs
  together with computed results (`expanded_entries`, chart-ordered
  `account_totals` and `journal_totals`, `income_statement`, `balance_sheet`,
  and optional `receipts`).

#### Bug Fixes

* **Chart of accounts `equity` type:** writing `equity` (any capitalization) as
  an account type in a chart of accounts is now recognized as `:equity` instead
  of being misclassified as `:expense` by its first letter (`E`). Exact type
  words (`asset`, `liability`, `equity`, `income`, `expense`) are checked before
  the legacy first-letter fallback (`A`, `L`, `O`, `I`, `E`).
* **Empty entry lines rejected:** date-only entry lines in general journals and
  account-less entry lines in regular journals are now rejected with
  `IncorrectSequenceError` instead of crashing report formatting.
* **Full dates with `@date_prefix:`:** an entry written with a full
  `YYYY-MM-DD` date is no longer prefixed again when `@date_prefix:` is active.

#### Breaking Changes: Command Line and Shell

* **HTML-only default:** `write_reports` now writes only HTML (`html`) by
  default instead of HTML, PDF, and text. When no format is specified, a short
  hint listing the other available formats is printed to stderr after reports
  are written (at most once per shell session). To keep the previous output and
  suppress the hint, pass `--format html,pdf,txt` (or `-f html,pdf,txt`), or
  set `ROCKBOOKS_OPTIONS='--format html,pdf,txt'`. RockBooks never deletes old
  reports, so existing `pdf/` and `txt/` directories from earlier runs remain
  on disk and will no longer be updated unless you select those formats; remove
  them if you no longer need them.
* **`--input_dir` renamed to `--input`:** the long option for `-i` is now
  `--input` (accepting either a `.txt` directory or a `.json`, `.yaml`, or
  `.yml` file). `--input_dir` is no longer accepted, so update any scripts,
  aliases, or `ROCKBOOKS_OPTIONS` values to use `--input` or `-i`. The short
  `-i` option and internal `run_options.input_dir` attribute are unchanged.
* **Unexpected command arguments rejected:** on the command line, commands that
  take no arguments (all commands except `receipts` and `export_data`,
  including `w`, `check`, `c`, `jo`, `h`, `proj`, and `rel`) now reject extra
  arguments as a `BadCommandError` (for example, `rock_books w pdf` or
  `rock_books check foo`) instead of silently ignoring them.
* **Boolean options now require explicit values:** `-e`/`--extra_output_line`,
  `-v`/`--verbose`, and `--receipts` now require an explicit Boolean value
  (`true`, `t`, `yes`, `y`, `+` or `false`, `f`, `no`, `n`, `-`). Bare and
  `--no-` forms are no longer accepted; update any scripts, aliases, or
  `ROCKBOOKS_OPTIONS` values:
  * `-v` / `--verbose` -> `-v true` / `--verbose true`
  * `--no-verbose` -> `-v false` / `--verbose false`
  * `-e` / `--extra_output_line` -> `-e true` / `--extra_output_line true`
  * `--no-extra_output_line` -> `-e false` / `--extra_output_line false`
  * `--receipts` -> `--receipts true`
  * `--no-receipts` -> `--receipts false`
* **`-v` / `--verbose` writes to stderr:** `Run Options:` output from `-v` /
  `--verbose` is now written to stderr instead of stdout so stdout-piped
  commands such as `rock_books -v true exp json -` remain clean.
* **`-h` / `--help` shows help only:** `-h`/`--help` now replaces any remaining
  command and arguments with `help` and turns off shell mode (`-s`), so
  `rock_books w -h` and `rock_books -s -h` (including with `-s` in
  `ROCKBOOKS_OPTIONS`) show help instead of writing reports or starting the
  shell. Invalid option values (including unknown or cleared formats) are still
  reported first.

#### Breaking Changes: Input Format

* **Stricter document header rules:** header directives other than
  `@date_prefix:` (`@doc_type`, `@title`, `@entity`, `@start_date`, `@end_date`
  in charts; `@doc_type`, `@title`, `@short_name`, `@account_code`,
  `@debit_or_credit` in journals) may now appear only once and before any
  accounts or entries. Regular journals always require `@account_code` (even
  with zero entries), and general journals reject `@account_code` and
  `@debit_or_credit`.
* **Own-account reference warning:** if a regular journal entry references the
  journal's own `@account_code`, RockBooks still loads it (the amounts net out)
  and prints a warning to stderr.
* **Receipts separated from descriptions:** `Receipt:` lines are stored only in
  an entry's `receipts` list (not inside `description`), blank `Receipt:` lines
  are dropped, and reports render `Receipt:` lines after `description`.
* **Unique document file names:** document file names in a book set must be
  unique case-insensitively (for example, `j.txt` and `J.txt` cannot coexist).

#### Breaking Changes: Ruby API

* **`BookSetReporter.new` defaults to HTML only and takes `run_options:`:**
  `BookSetReporter.new(book_set, run_options:, formats: nil, ...)` now requires
  a `run_options:` keyword argument, since `BookSet` no longer holds CLI run
  options. `BookSetReporter.all_reports(book_set, run_options:)` and
  `BookSetReporter.generate(book_set, run_options:, ...)` replace
  `BookSet#all_reports`. When `formats:` is omitted or `nil`, it writes HTML
  only; library callers wanting HTML, PDF, and text must pass
  `formats: %w[html pdf txt]`. Invalid or empty `formats:` values (including
  `[]`, `''`, and `:clear`) raise `RockBooks::FormatError` (a new subclass of
  `RockBooks::Error`).
* **Pure immutable model classes:** `BookSet.new(chart_of_accounts:,
  journals:)`, `ChartOfAccounts.new`, `Journal.new`, `JournalEntry.new`,
  `AcctAmount`, `Account`, `AccountType`, `EntryLine`, `TextBlock`, and
  `ExpandedEntry` are immutable value objects (`ChartOfAccounts` and `Journal`
  instances are frozen; `BookSet` freezes its `journals` and caches sorted
  expanded views lazily). `JournalEntry` now stores canonical input lines (and
  `total` on regular journals) instead of pre-expanded `acct_amounts` and
  `doc_short_name`, and `JournalEntry.new` enforces entry balance (`lines` must
  sum to `total` for regular entries and to `0.00` for general entries).
  Debit/credit postings are derived via `Journal#expand_entry` /
  `Journal#expanded_entries` as `ExpandedEntry` instances, and the entry
  query/sort class methods (`entries_acct_amounts`,
  `entries_containing_account_code`, `total_for_code`, `sorted_by_date`,
  `sorted_by_amount_descending`) moved from `JournalEntry` to `ExpandedEntry`.
  `Journal#==` compares canonical document fields (including `text_file_name`
  and `items`) and no longer compares `chart_of_accounts`. `Journal.from_string`
  and `Journal.from_file` now require complete headers (`@doc_type`, `@title`,
  `@short_name`, plus `@account_code` on regular journals). `BookSetLoader.load`
  accepts a `.txt` directory path, a `.json`/`.yaml`/`.yml` file path, a
  `Pathname`, or a `run_options` object. `ReportContext.new` accepts an optional
  `extra_output_line:` keyword defaulting to
  `RockBooks::DEFAULT_EXTRA_LINE_ENABLED`.
* **Legacy Ruby-tagged YAML / JSON serialization removed:** old
  `!ruby/struct:RockBooks::AcctAmount` and `JournalEntry` YAML dumps (including
  pre-v0.13 Float dumps) are no longer loadable, `AcctAmount` is immutable, and
  legacy `AcctAmount#to_json`, `JournalEntry#to_json`, and
  `Journal#to_h`/`to_json`/`to_yaml` are removed in favor of
  `BookSet#to_h`/`to_json`/`to_yaml` and `RockBooks::Serialization::Serializer`.
* **Text parsers extracted:** `ChartOfAccounts.from_lines`,
  `Journal.from_lines`, `JournalEntryBuilder`, and `Journal` parse-state
  accessors (`date_prefix`, `filespec`, `chart_of_accounts`, `*_rejected?`) are
  removed; text parsing is handled by `RockBooks::Text::ChartOfAccountsParser`,
  `RockBooks::Text::JournalParser`, and `RockBooks::Text::EntryLineParser`,
  with shared validation in `RockBooks::Validation::BookSetValidator`.

### v0.13.0 (2026-12-16)

This release makes amounts exact, corrects the balance sheet, reports all input
errors in one run, and validates input more strictly. Some existing input files
may now be rejected; run the new `check` command to find out.

If you use RockBooks only from the command line, the
[Ruby API](#breaking-changes-ruby-api) section does not concern you.

#### New Features

* **`check` command:** validates the input files without writing reports.
* **All errors in one run:** all the errors in the input files are reported,
  instead of only the first.
  * An error affecting many lines is reported once where possible.
  * The value of a misspelled `@date_prefix` directive is still used to check
    dates if it is a valid prefix. If not, the dates that depend on it are not
    checked.
  * If one of the chart of accounts' dates is invalid, entries are checked
    against the other, and the invalid one is shown as `(unknown)`.
  * Two problems are reported before the files' contents are checked: input
    files that are not valid UTF-8, and anything other than exactly one chart
    of accounts. Correct them to see the other errors.
* **Account code suggestions:** when a journal uses a code that is not in the
  chart of accounts, similar ones are suggested, e.g. `Did you mean 'supplies'?`
  for `supplis`.
* **Better error messages:** validation errors include file paths, and parse
  errors include 1-based line numbers.
* **Chart of accounts report:** `write_reports` also writes the chart of
  accounts (`chart_of_accounts.txt`, `.pdf`, and `.html`), with a button for it
  on the HTML index page. It is also in `BookSet#all_reports`, as
  `:chart_of_accounts`.
* **`mkdown2pdf` command:** a standalone CLI that renders Markdown files to PDF
  and HTML.
* **Blank line between transactions:** the journal, all-transactions, and
  single-account reports separate transactions with a blank line. This is on by
  default, so these reports are longer than before; turn it off with
  `--no-extra_output_line` (or `-e false`).

#### Bug Fixes

* **Balance sheet:** it no longer always reports a `(Discrepancy)` equal to net
  income.
  * The period's net income (not closed into retained earnings) is now in the
    equity section and its total, as "Current Period Retained Earnings
    (Tentative)". The line is omitted when zero.
  * The `Assets - (Liabilities + Equity)` check line is removed, since it could
    now only ever show `0.00 (Ok)`: entries must balance, and duplicate chart
    account codes are rejected.
* **Amounts:** monetary amounts use exact `BigDecimal` arithmetic instead of
  `Float`, in calculations and in report formatting.
* **Journal report:** the first leg of 2-line general journal entries is no
  longer dropped.
* **Receipts:**
  * Unused receipts are looked for in the correct directory, and receipt paths
    outside the receipts directory are not followed.
  * `--no-receipts` is handled correctly during report generation.
* **HTML reports:** report bodies, metadata comments, and index page content are
  HTML-escaped.
* **Output directory:** it is created only when reports are written, so commands
  such as `journals`, `chart_of_accounts`, `receipts`, and the shell no longer
  create an empty one.
* **Unwritable reports:** a report directory or file that cannot be written
  (e.g. because of permissions or a full disk) now raises `RockBooks::Error`
  when reports are written, instead of failing at startup or crashing with a
  backtrace.
* **Shell:** if reloading the data fails, the previously loaded data is
  discarded rather than used by later commands.
* **Ruby API:** fixed the arity of `BookSet#all_reports`, and `NameError`s in
  `BookSetLoader` and `Journal.acct_amounts_in_documents`.

#### Improvements

* **Offline index page:** the HTML report index no longer needs the Bootstrap
  4.2.1 and jQuery 3.3.1 CDNs (jQuery was loaded without an integrity hash). It
  uses native `<details>`/`<summary>` elements and an embedded stylesheet.
* **Report templates:** each is read and compiled once per process instead of on
  every render. Report output is unchanged.
  * An edited bundled template takes effect only in a new process (the next
    `rock_books` run, or after restarting `rock_books --shell`).
  * A template rendered inside another (other than inside itself) can no longer
    overwrite that template's output.
* **Input files:** each is read once when loading a book set, instead of once to
  find its `@doc_type` and again to parse it, so a file edited during loading
  cannot be typed from one version and parsed from another.
* **Sorting:** journal entries are sorted once by date and once by amount,
  instead of for every report and account.
* **Account lookup:** accounts are found by code with a hash instead of by
  scanning the account list.
* **Receipts report:** existing and missing receipts are sorted by receipt path,
  then journal, and each receipt is listed once per journal.
* **Generation time:** all the reports of a run show the same time, and a UTC
  time is shown once instead of as `<time> (<same time>)`.
* **Index page:** the "Original Input Documents" button is now labeled "Original
  Input Documents (including Journals)".

#### Project and Packaging

* Replaced Travis CI with GitHub Actions (Ruby 3.3, 3.4, 4.0), and added RuboCop
  configuration.
* Added release scripts, a release checklist
  ([RELEASING.md](https://github.com/keithrbennett/rock_books/blob/main/RELEASING.md)),
  and weekly security audits of the dependencies.
* Removed `rake release`, which published the gem without any checks.
* The gemspec refuses to load outside a git checkout, or if git tracks none of
  the files to package, instead of building a gem without any files.
* Aligned the gemspec and README license metadata to Apache-2.0, matching
  `LICENSE.txt`.
* The gemspec's homepage is the GitHub repository instead of a placeholder, and
  publishing the gem to RubyGems.org requires multi-factor authentication.
* Added an attribution and license notice (`assets/fonts/README.md`) for the
  bundled JetBrains Mono font (Apache-2.0).
* The README's screenshot of the report index page shows the sample data and is
  current. `rake docs:screenshot` retakes it when the page changes, and the
  pre-release check fails if it is out of date.

#### Breaking Changes: Requirements

* **Ruby:** 3.3 or later is required (3.3, 3.4, and 4.0 are supported).
* **`os`:** this unused runtime dependency is removed.
* **`bigdecimal`:** `~> 3.1` is a new runtime dependency (the range compatible
  with `prawn`'s `ttfunk` dependency). This matters only to programs that load
  RockBooks without Bundler:
  * If no `bigdecimal` is active when any RockBooks file is first required,
    `~> 3.1` is activated (when installed). A later
    `gem 'bigdecimal', '>= 4'` then raises `Gem::LoadError`. To avoid this, use
    Bundler, or activate your `bigdecimal` before requiring RockBooks.
  * If `bigdecimal` 4.x is already active, or is the only one installed,
    individual non-report files (e.g. `rock_books/documents/journal`) can be
    required, but anything that loads `prawn`, including `require 'rock_books'`
    itself, fails with a version conflict.
* **New runtime dependencies:** `kramdown` `~> 2.6` and `kramdown-parser-gfm`
  `~> 1.1` (for `mkdown2pdf`), and `matrix` `~> 0.4.3` and `ostruct`
  `~> 0.6, >= 0.6.3` (no longer default gems in newer Rubies).
* **Raised dependency versions:** `amazing_print` `~> 3.0` (was
  `>= 1.4.0, < 2`), `prawn` `~> 2.5` (was `>= 2.4.0, < 3`), `pry` `~> 0.16`
  (was `>= 0.14.2, < 2`), and `tty-progressbar` `~> 0.18, >= 0.18.3` (was
  `0.18.2`).
  * With `amazing_print` 3, the metadata comment at the top of each HTML report
    writes its keys as `RBCreator: "..."` instead of `:RBCreator => "..."`.

#### Breaking Changes: Input Files

Except where noted, each of the following is now an error.

##### All Files

* **Encoding:** files are always read as UTF-8, regardless of the locale. A file
  that is not valid UTF-8 is reported by name. A byte order mark, which could
  hide the `@doc_type` line, is skipped.
* **Invalid `@doc_type`:** a `.txt` file in the input directory whose type is
  not exactly `chart_of_accounts`, `journal`, or `general_journal`. Previously,
  the file was silently ignored, or, if its type contained `journal` (e.g.
  `generaljournal`), loaded as a regular journal.
* **Malformed `@doc_type` line:** e.g. `@doc_type journal`, `@doctype: journal`,
  or `doc_type: journal`.
  * A file of notes is still ignored, unless it has a line that begins with
    `doc_type:`, `@doc_type`, or a common misspelling of the latter.
  * `Journal` and `ChartOfAccounts` also reject invalid and malformed
    `@doc_type` lines, including those like `@doctype journal` that a journal
    previously accepted as description text.
* **Unknown directives:** identifier-shaped `@<name>:` directives
  (`/\A@[A-Za-z_][\w.-]*:/`) that are not recognized, e.g. the old `@account:`
  (use `@account_code:`). Plain description lines starting with `@`, such as
  `@TODO` or `@10:30 lunch`, are still allowed.
* **Titles:** a missing `@title`.

##### Chart of Accounts

* Malformed lines.
* **Account codes:** a character other than a letter, digit, underscore,
  hyphen, or period anywhere in the code. Previously only the last character was
  checked.
* Duplicate account codes.
* A `@start_date` later than the `@end_date`.

##### Journals

* **Amount format:** amounts must be plain decimal numbers (optional sign,
  digits, optional decimal point and digits). Exponent (`1e2`), underscore
  (`1_000`), hexadecimal (`0x10`), and leading- or trailing-point (`.5`, `5.`)
  forms are rejected. All were previously accepted, though `5.` only on Ruby 3.4
  and later.
* **Fractional cents:** amounts with more than 2 decimal places, e.g. `1.005`.
  Trailing zeros, e.g. `1.250`, are still accepted.
* **Unbalanced entries:** entries must balance exactly, with no rounding
  tolerance. Any imbalance raises `TransactionNotBalancedError`.
* **`@debit_or_credit`:** invalid values.
* **Short names:** a missing, duplicate, reserved, or invalid `@short_name`. It
  must match `/\A\w[\w.-]*\z/`. The reserved names are those of the built-in
  reports, now including `chart_of_accounts`.
  * Duplicate and reserved names are found regardless of letter case, e.g.
    `Visa` and `visa`.
  * `@short_name` must come before the first entry.
* **`@date_prefix`:** a value that cannot begin a valid `YYYY-MM-DD` date, even
  if no entries use it.
* **Malformed directives:** a line that starts with the name of a journal
  directive, in any letter case, but lacks either its colon or its `@`, or has a
  space before the colon, e.g. `@date_prefix 2018-`, `@title : X`, or
  `account_code: ck`. Previously, after an entry, such a line was silently added
  to the entry's description, so that, for example, later dates could get the
  wrong year.
  * `title:` without the `@` is still accepted as description text.
  * A `date_prefix` line is also an error if it lacks both, or has a common
    misspelling such as `date-prefix` or `prefix`. Without an `@`, `prefix` is
    an error only if followed by a year and hyphen, e.g. `prefix: 2018-`.

##### Receipts and Invoices

These are not errors, but are handled differently:

* Receipt paths that are absolute, contain `..` segments, or resolve outside the
  receipts directory (via symlinks) are treated as missing.
* Unused receipts are looked for in the receipts directory itself, rather than
  in a `receipts` directory within it.
* Blank `Receipt:` placeholder lines are ignored.
* In HTML reports, only standalone `Receipt:` / `Invoice:` lines are
  hyperlinked, not mid-line prose. Link path segments are URL-encoded, and
  unsafe paths (absolute, `..`, control characters, or directory-only) are not
  linked.

#### Breaking Changes: Command Line and Shell

* **Blank directory options:** a blank `-i`/`--input_dir`, `-o`/`--output_dir`,
  or `-r`/`--receipt_dir` value (e.g. from an unset shell variable) is rejected
  instead of being treated as the current directory.
* **Directory options starting with `=`:** these are rejected, rather than
  creating a directory named `=DIR`, because `-o=DIR` is parsed as `=DIR`. Write
  `-o DIR`, `-oDIR`, or `--output_dir=DIR`, or `./=NAME` for a directory whose
  name starts with `=`.
* **When options are checked:** like other invalid options, the two above are
  also rejected with `-h` or the `proj` command, and when they come from
  `ROCKBOOKS_OPTIONS`. An invalid `receipts` option is now rejected before the
  book set is loaded.
* **Shell `$filter` removed:** no report accepts a filter any more. `$filter`
  applied to the `rep[orts]` and `w[rite_reports]` commands, but only to some of
  the reports.
* **Shell filter helpers removed:** the bare `year`, `month`, `account_code`,
  etc. are gone, but entries can still be filtered directly:
  `JournalEntryFilters.filter(book_set.all_entries,
  JournalEntryFilters.year(2024))`.
* **Amounts in the shell:** `inspect`, `p`, and `pp` output of `AcctAmount`s and
  journal entries (e.g. from the `aaa` command) shows `BigDecimal` notation,
  such as `amount=-0.1234e2` for `-12.34`.
* **Zero amounts in reports:** these are always `0.00`. Previously, a negated
  zero could print as `-0.00`.

#### Breaking Changes: Ruby API

##### Errors

* All custom errors are now subclasses of `RockBooks::Error`.
* When more than one error is found in the input files, a
  `RockBooks::MultipleErrors` is raised, with the individual errors in its
  `errors`. A single error is still raised as its own class.

##### Amounts and Serialization

* **`Float` arguments:** a `Float` passed to, e.g., `AcctAmount.new` becomes its
  shortest decimal representation, including any binary error it already has
  (`0.1 + 0.2` becomes `0.30000000000000004`). Pass `String`, `Integer`, or
  `BigDecimal` amounts for exact values.
* **YAML:** dumps (e.g. `Journal#to_yaml`) contain `!ruby/object:BigDecimal`
  amounts, so `YAML.safe_load` / `YAML.load` must include `BigDecimal` in
  `permitted_classes`. Older dumps with `Float` amounts still load, and are
  converted by `AcctAmount`.
* **JSON:** `Journal#to_json` serializes entries as JSON objects (previously
  each was an opaque `Struct#to_s` string), with dates as `YYYY-MM-DD` strings
  and amounts as exact decimal strings such as `"12.34"`.
* **Report data hashes:** these (e.g. from `BsIsData` and `JournalData`) contain
  `BigDecimal` amounts, which the `json` library serializes as strings in
  scientific notation, e.g. `"0.13e5"`. Use `RockBooks.format_amount` or
  `BigDecimal#to_s('F')` for plain decimal strings.

##### Balance Sheet Data

* `BsIsData#bal_sheet_data` includes
  `sections[:equity][:current_period_retained_earnings]`.
* `sections[:equity][:total]` includes that amount, so it differs from the sum
  of `sections[:equity][:acct_totals]` when net income is non-zero.
* `bal_sheet_data[:grand_total]` (`Assets - (Liabilities + Equity)`) is
  therefore `0` for valid books, rather than the period's net income.
* `section_data(:equity)` returns the equity accounts only, without the current
  period retained earnings.

##### Frozen Objects

Changing any of these raises `FrozenError`:

* `ChartOfAccounts#accounts` and its `Account` entries, including their code and
  name strings.
* The arrays returned by `BookSet#all_entries` (`ae` in the shell) and the new
  `BookSet#all_entries_by_amount` (sorted by descending amount). All reports
  share them, including as the `:entries` values of
  `MultidocTxnReportData#fetch` and `MultidocTxnByAccountData#fetch`, and so in
  `BookSet#all_reports`. Both are also available on `ReportContext`. Use `dup`,
  or a non-mutating method such as `sort_by`, to get a copy.
* The section hashes returned by `bal_sheet_data`, `inc_stat_data`, and
  `section_data`, their `:acct_totals` hashes, and `journals_acct_totals`.

##### Keyword Arguments

These now take keyword arguments. Positional calls raise `ArgumentError`.

* Text report classes, `new(data:, context:)`: `BalanceSheet`,
  `IncomeStatement`, `JournalReport`, `MultidocTransactionReport`,
  `MultidocTransactionByAccountReport`, `ReceiptsReport`, and `TxOneAccount`.
  (Previously, their argument order varied.)
* Report data classes (the one-argument `BsIsData.new(context)` and
  `MultidocTxnByAccountData.new(context)` are unchanged):
  * `JournalData.new(journal:, context:)`
  * `MultidocTxnReportData.new(context:, sort_by:)`
  * `TxOneAccountData.new(context:, account_code:)`
  * `ReceiptsReportData.new(all_entries:, receipt_dir:)`
  * `BsIsSectionData.new(type:, context:, journals_acct_totals:)`. This is now a
    plain class, without `Struct` methods such as `to_a`, `members`, or the
    setters.
* Others:
  * `IndexHtmlPage.new(context:, metadata:, run_options:)`
  * `JournalEntry.new(date:, acct_amounts: [], doc_short_name: nil,
    description: '', receipts: [])`. The shorthand `JournalEntry[date: ...]`
    works, but `JournalEntry[date, acct_amounts, ...]` does not.
  * `Journal.entries_in_documents(documents, filter: nil)`
  * `Journal.acct_amounts_in_documents(documents, entries_filter: nil,
    acct_amounts_filter: nil)`
  * `DateRangeError.new(date:, start_date:, end_date:, extra_string: nil)`
  * `ChartOfAccounts.new(input_lines, filespec: nil)`

##### Renamed

| Old | New |
| --- | --- |
| `CommandLineInterface::HELP_TEXT` | `RockBooks::HELP_TEXT` |
| `JournalReport#report_data` | `JournalReport#data` |
| `JournalEntry.sort_entries_by_date!` | `JournalEntry.sorted_by_date` |
| `JournalEntry.sort_entries_by_amount_descending!` | `JournalEntry.sorted_by_amount_descending` |

The two `sorted_by_...` methods return a new array instead of sorting their
argument in place.

##### Removed

* **Filters:**
  * The `filter` parameters of `BookSet#all_reports`, `BookSetReporter.new`,
    `JournalData.new`, `MultidocTxnReportData.new`, and `JournalReport.new`.
    Passing the old extra argument raises `ArgumentError`.
  * The `JournalData#filter` and `BookSetReporter#filter` readers.
  * `BookSet::FILTERS`; use `JournalEntryFilters`.
* **Input file reading:** `ParseHelper.find_document_type_in_file` and
  `BookSetLoader.get_files_with_types`. Use `BookSetLoader.read_input_files`
  with `BookSetLoader.document_types` instead.
* **`AcctAmount`:** `create_with_chart_validation`, and the unused
  `:journal_entry_context` member. `JournalEntryBuilder` now validates the
  account codes in the entry line itself, and only `Journal` validates the
  journal's main account, when it parses `@account_code`.
* **`JournalEntryBuilder`:** `validate_acct_amount_token_array_size`.
* **`Journal::Entry`:** this unused `Struct` is removed.

##### Other Changes

* `BookSetLoader.select_files_of_type` takes one or more type names, not a
  regular expression.
* `ChartOfAccounts`'s parsing methods (`parse_line`, `parse_lines`,
  `parse_date`, `check_for_missing_fields`) are private.
* `JournalEntryBuilder#convert_amounts_to_floats` is now
  `convert_amounts_to_decimals(tokens, collector)`, and
  `build_acct_amount_array` takes a third argument, `collector`.
* `BookSetReporter.new(book_set, report_time: Time.now)` replaces
  `BookSetReporter.new(book_set, output_dir, filter = nil)`. The output
  directory comes from the book set's run options.
* `ReportContext.new(book_set, report_time: Time.now)` replaces the `Struct`
  `ReportContext.new(chart_of_accounts, journals, page_width)`. It is now a
  plain class, without `Struct` methods or setters; its readers include
  `report_time` and those delegated to the book set.
* `BookSetReporter#progress_bar` is created by each `generate` call (so a
  reporter can run again after a failure), and is `nil` before the first one.


### v0.12.0

* Fix balance sheet grand total computation.
* Update bundler version constraint to ">= 2.2.33" as per dependabot.


### v0.11.0

* Add and fix documentation, especially addition of REPORTS.md about viewing the
  generated reports.
* Add "Original Input Documents" and "Browse All Data Files" buttons to
  generated index.html.


### v0.10.0

* Add invoice hyperlinks to generated HTML.
* Improve documentation.
* Add progress bar to report generation.
* Change 'proj[ect]' command to print the project home page URL, rather than
  call `open` on it. This makes the command useful in more cases and removes
  environment dependency.
* Remove interactive 'display reports' option. It's not that useful and easy
  enough to write all reports to disk and selectively view them.
* Fix rep[orts] interactive option.
* Fix and refactor handling of receipt data on command line.
* Add styling to report HTML pages, mostly for centering the reports, increasing
  the font size, and providing a faint blue background.


### v0.9.0

* Center generated index.html's content.
* Improve report headings.
* Fix index.html hyperlinks to resource (receipts, invoices, statements,
  worksheets) directories.
* Fix cases where split journal entries were not included in the journal report.


### v0.8.0

* Add metadata to PDF and HTML reports
* Add report generation timestamp and accounting period to all reports.
* Refactoring and cleanup.


### v0.7.1

* Refactor report helpers. 
* Improve/reduce text output during reporting.
* Add title to HTML reports.
* Minor fixes.


### v0.7.0

* Dependencies on external commands in Linux and Mac OS for generating PDF and
  HTML files has been eliminated, using the prawn gem for PDF and simple ERB
  templating for HTML.
* Massive refactoring of reports to separate data generation from presentation.
* Reports are now computed and then written one at a time. Previously they were
  all computed, then all written.
* ERB is now used for generating text reports.
* Fix receipt hyperlinks in HTML output.
* Improve some error output.
* Various minor improvements and bug fixes.


### v0.6.1

* Linux PDF generation fixed by using wkhtmltopdf instead of cupsfilter.

### v0.6.0

* Linux support added!

### v0.5.0

* Add receipt hyperlinks to HTML output.


### v0.4.0

* Sort unused receipts alphanumerically.
* Add 'x' receipts option for reporting both missing and unused receipts.
* Fix: journals were showing journal account instead of the other account in
  each transaction.
* Improve Receipts report.


### v0.3.0

* Added ability to report unused receipts.
* Errors now include more context information.
* Improved chart of accounts validation.
* Change license from MIT to Apache 2.


### v0.2.1

* Add help text to readme.


### v0.2.0

* Add instruction manual, modify readme.
* Overhaul generated index.html.
* Add accounting period start and end date to configuration and reports.
* Add validation of transaction dates to ensure within configured date range.
* Make report hash / OpenStruct keys consistently symbols.

### v0.1.6

* Fixed PDF output; PDF files were corrupt because cupsfilter starting sending
output to stderr at some point.


### v0.1.4, v0.1.5

* Intermediate unsatisfactory fixes, these versions were published but yanked. 


### v0.1.3

* Report output now goes to separate txt, html, and pdf subdirectories.
* Add vendor.yml to exclude generated report files from language reporting.
* Use .gitattributes instead of vendor.yml to specify vendored code.
* Add == methods to ChartOfAccounts and Journal classes.
* Rename input files from .rbt to .txt.
* Convert sample input files to DOS line endings.
* Add validation that transaction is balanced.
* Fix so that requesting help shows correct help text, and that passing no args
  on cmd line triggers help.
* Implement more helpful error messages, with document short name, line number,
  and line text.
* Add JournalEntryContext and TransactionNotBalancedError classes.
* Add 'from_string' methods to Journal and ChartOfAccounts.


### v0.1.2

* Improve error message when the needed directories do not exist. 


### v0.1.1

* Fix startup error.


### v0.1.0

* First release.

