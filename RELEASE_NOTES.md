# Release Notes

[[go to README](README.md)]

### v0.13.0 (Unreleased)

* Add standalone `mkdown2pdf` CLI for rendering Markdown files to PDF and HTML.
* Migrate monetary amounts from `Float` to exact `BigDecimal` arithmetic
  (removing float-rounding tolerance hacks and unifying balance checks), and
  format report amounts from `BigDecimal` rather than via `Float`.
* Fix core accounting and reporting bugs (`BookSet#all_reports` arity,
  `BookSetLoader` and `Journal.acct_amounts_in_documents` `NameError`s,
  `JournalReport` dropping the first leg of 2-line general journal entries,
  `ReceiptsReportData` unused-receipt scan root and path containment,
  `--no-receipts` handling during report generation).
* HTML-escape report bodies, metadata comments, and index page content; anchor
  and URL-encode `Receipt:` / `Invoice:` hyperlinks.
* Subclass all custom errors from `RockBooks::Error` and include file paths (and
  1-based line numbers for parse errors) in validation errors.
* Fix the balance sheet always reporting a `(Discrepancy)` equal to net income:
  the period's net income (not closed into retained earnings) is now shown in
  the equity section as a "Current Period Retained Earnings (Tentative)" line
  and included in the equity total (omitted when zero), so assets equal
  liabilities plus equity. The `Assets - (Liabilities + Equity)` check line has
  been removed from the balance sheet: with net income now included in equity,
  journal entries required to balance, and duplicate chart account codes now
  rejected (a code listed under two account types would have been counted in
  both sections), it could only ever show `0.00 (Ok)`.
* Make the HTML report index page self-contained so it works offline: remove the
  Bootstrap 4.2.1 and jQuery 3.3.1 CDN dependencies (jQuery was loaded without
  an integrity hash), replacing the collapsible sections with native
  `<details>`/`<summary>` elements and the Bootstrap styles with an embedded
  stylesheet.
* Add an attribution and license notice (`assets/fonts/README.md`) for the
  bundled JetBrains Mono font (Apache-2.0).
* Create the output directory only when writing reports: read-only commands
  (such as `journals`, `chart_of_accounts`, `receipts`, and the shell) no longer
  create an empty reports directory. A report directory that cannot be created,
  or a report file that cannot be written (such as in an unwritable output
  directory or on a full disk), now raises `RockBooks::Error` when reports are
  written, instead of failing at startup or crashing with a backtrace.
* Read and compile each report template once per process instead of on every
  render (one run over the sample data compiled 11 of the 12 bundled templates
  119 times). Report output is unchanged; an edited bundled template now takes
  effect only in a new process (the next `rockbooks` run, or after restarting
  `rockbooks --shell`). Each template now gets an output variable derived from
  its whole path within the templates directory, so a template rendered inside
  another (other than inside itself) cannot overwrite that template's output.
* Read each input file once when loading a book set, instead of once to find
  its `@doc_type` and again to parse it, so a file edited during loading can
  no longer be typed from one version and parsed from another.
* Look up chart of accounts entries by code with a hash instead of scanning the
  account list on every call.
* Sort the journal entries once by date, shared by the reports, and once by
  amount, for the by-amount transaction report, instead of re-sorting them for
  every report and account. The new `BookSet#all_entries_by_amount` returns
  the entries sorted by descending amount; it is also available on
  `ReportContext`, along with `all_entries`.
* Suggest similar account codes when a journal uses a code that is not in the
  chart of accounts, e.g. `Did you mean 'supplies'?` for `supplis`.
* Report all the errors in the input files in one run, instead of stopping at
  the first one. An error affecting many lines is reported once where possible.
  For example, the value of a misspelled `@date_prefix` directive is still used
  to check dates if it is a valid prefix (if not, the dates that depend on it
  are not checked), and if one of the chart of accounts' dates is invalid,
  entries are checked against the other (the invalid one is shown as
  `(unknown)`).
* Add a `check` command, which validates the input files without writing
  reports.
* In the shell, if reloading the data fails, the previously loaded data is
  discarded rather than used by later commands.
* Replace Travis CI with GitHub Actions (Ruby 3.3, 3.4, 4.0) and add RuboCop
  configuration.
* Add release scripts and a checklist
  ([RELEASING.md](https://github.com/keithrbennett/rock_books/blob/main/RELEASING.md)),
  and weekly security audits of the dependencies. `rake release`, which
  published the gem without any checks, is removed.
* **Breaking / Migration notes:**
  * When more than one error is found in the input files, a
    `RockBooks::MultipleErrors` is raised, with the individual errors in its
    `errors`. A single error is still raised as its own class.
  * Removed `AcctAmount.create_with_chart_validation`; `JournalEntryBuilder`
    now validates the account codes in the entry line itself. The journal's
    main account is validated only by `Journal`, when it parses
    `@account_code`.
  * In `JournalEntryBuilder`, removed
    `validate_acct_amount_token_array_size`, and changed the parameters of
    `convert_amounts_to_decimals` and `build_acct_amount_array`.
  * An `@date_prefix` that cannot begin a valid `YYYY-MM-DD` date is now an
    error itself, even if no entries use it.
  * A journal line that starts with the name of a journal directive, in any
    letter case, but lacks either its colon or its `@`, or has a space before
    the colon (e.g. `@date_prefix 2018-`, `@title : X`, or `account_code: ck`),
    is now an error. (`title:` without the `@` is still accepted as description
    text.) So is a `date_prefix` line lacking both, or with a common misspelling
    such as `date-prefix` or `prefix` (without an `@`, `prefix` is an error only
    if followed by a year and hyphen, e.g. `prefix: 2018-`). Previously, after
    an entry, such a line was silently added to the entry's description and
    otherwise ignored, so that, for example, later dates could get the wrong
    year.
  * A `.txt` file in the input directory whose `@doc_type` is not exactly
    `chart_of_accounts`, `journal`, or `general_journal`, or whose `@doc_type`
    line is malformed (e.g. `@doc_type journal`, `@doctype: journal`, or
    `doc_type: journal`), is now an error. Previously, such a file was silently
    ignored, or, if its type contained `journal` (e.g. `generaljournal`),
    loaded as a regular journal. A file of notes without such a line is still
    ignored, but one with a line that begins with `doc_type:`, `@doc_type`, or a
    common misspelling of the latter is not. `Journal` and `ChartOfAccounts`
    also reject invalid and malformed `@doc_type` lines, including those like
    `@doctype journal` that a journal previously accepted as description text.
  * Input files are now always read as UTF-8, regardless of the locale. A UTF-8
    byte order mark, which could hide the `@doc_type` line, is skipped, and a
    file that is not valid UTF-8 is reported by name.
  * `BookSetLoader.select_files_of_type` now takes one or more type names, not a
    regular expression.
  * A chart of accounts whose `@start_date` is later than its `@end_date` is
    now an error.
  * `CommandLineInterface::HELP_TEXT` is now `RockBooks::HELP_TEXT`. Command
    line behavior is unchanged, except that an invalid `receipts` option is
    now rejected before the book set is loaded.
  * `ChartOfAccounts#accounts` and its `Account` entries (including their code
    and name strings) are now frozen after parsing, and `ChartOfAccounts`'s
    parsing methods (`parse_line`, `parse_lines`, `parse_date`,
    `check_for_missing_fields`) are now private.
  * `BookSet#all_entries` (`ae` in the shell) and the new
    `BookSet#all_entries_by_amount` return frozen arrays shared by all
    reports; sorting or otherwise changing them raises `FrozenError`. Use
    `dup` (or a non-mutating method such as `sort_by`) to get a copy. The
    same frozen arrays are the `:entries` values in the transaction report
    data (`MultidocTxnReportData#fetch` and `MultidocTxnByAccountData#fetch`,
    and so in `BookSet#all_reports`).
  * `JournalEntry.sort_entries_by_date!` and
    `JournalEntry.sort_entries_by_amount_descending!` are renamed
    `JournalEntry.sorted_by_date` and
    `JournalEntry.sorted_by_amount_descending`, and now return a new sorted
    array instead of sorting their argument in place.
  * Stricter input validation: unknown identifier-shaped `@<name>:` directives
    (`/\A@[A-Za-z_][\w.-]*:/`, e.g., old `@account:` — use `@account_code:`),
    invalid `@debit_or_credit` values, malformed chart lines, duplicate chart
    account codes, missing `@title`, and missing, duplicate, reserved, or
    invalid `@short_name` values (must match `/\A\w[\w.-]*\z/`) now raise
    `RockBooks::Error`. Plain description lines starting with `@` (such as
    `@TODO` or `@10:30 lunch`) remain allowed.
  * Receipt paths that are absolute, contain `..` segments, or resolve outside
    the receipts directory (via symlinks) are treated as missing in
    `ReceiptsReportData`, and unused-receipt scanning now uses `receipt_dir`
    directly (rather than `receipt_dir/receipts`). Blank `Receipt:` placeholder
    lines are ignored. Lexically unsafe paths (absolute, `..`, control
    characters, or directory-only paths) are not hyperlinked in HTML reports.
  * Only standalone `Receipt:` / `Invoice:` lines are hyperlinked (mid-line
    prose is no longer linked), and `href` path segments are URL-encoded.
  * Removed the unused `:journal_entry_context` member from `AcctAmount` and the
    unused `os` runtime dependency.
  * Removed `ParseHelper.find_document_type_in_file` and
    `BookSetLoader.get_files_with_types`, which read input files that
    `BookSetLoader.load` then read again; `load` no longer uses them. Use
    `BookSetLoader.read_input_files` with `BookSetLoader.document_types`
    instead.
  * The text report classes (`BalanceSheet`, `IncomeStatement`,
    `JournalReport`, `MultidocTransactionReport`,
    `MultidocTransactionByAccountReport`, `ReceiptsReport`, and
    `TxOneAccount`) now take keyword arguments: `new(data:, context:)`.
    Positional calls raise `ArgumentError`. (Previously three of them took
    `(report_context, data)` and four took `(data, report_context)`.)
    `JournalReport#report_data` is renamed `JournalReport#data`, matching
    the other report classes.
  * The two-argument report data classes also take keyword arguments now:
    `JournalData.new(journal:, context:)`,
    `MultidocTxnReportData.new(context:, sort_by:)`,
    `TxOneAccountData.new(context:, account_code:)`, and
    `ReceiptsReportData.new(all_entries:, receipt_dir:)`. (`JournalData` and
    `TxOneAccountData` took their context in different positions.) So do
    `IndexHtmlPage.new(context:, metadata:, run_options:)` and
    `BsIsSectionData.new(type:, context:, journals_acct_totals:)`
    (`BsIsSectionData` is now a plain class rather than a Struct, so it no
    longer has `Struct` methods such as `to_a`, `members`, or the setters).
    The one-argument `BsIsData.new(context)` and
    `MultidocTxnByAccountData.new(context)` are unchanged.
  * More constructors and methods take keyword arguments:
    * `JournalEntry.new(date:, acct_amounts: [], doc_short_name: nil,
      description: '', receipts: [])` (only `date:` is required). The
      positional Struct shorthand `JournalEntry[date, acct_amounts, ...]` no
      longer works either; `JournalEntry[date: ...]` does.
    * `Journal.entries_in_documents(documents, filter: nil)` and
      `Journal.acct_amounts_in_documents(documents, entries_filter: nil,
      acct_amounts_filter: nil)`, so the acct amounts filter can be given
      without passing `nil` for the entries filter.
    * `DateRangeError.new(date:, start_date:, end_date:, extra_string: nil)`.
    * `ChartOfAccounts.new(input_lines, filespec: nil)`, matching
      `Journal.new(chart_of_accounts, input_lines, filespec: nil)`.
    * `MarkdownProcessor.render_pdf(pdf_filespec, markdown_content,
      metadata: {})`, matching `render_html`'s `title:` keyword.
  * Aligned gemspec and README license metadata to Apache-2.0 (matching
    `LICENSE.txt`).
  * Requires Ruby `>= 3.3` (supports Ruby 3.3, 3.4, and 4.0).
  * A blank `-i`/`--input_dir`, `-o`/`--output_dir`, or `-r`/`--receipt_dir`
    value (e.g. from an unset shell variable) is now rejected as an invalid
    argument instead of being treated as the current directory. Like other
    invalid options, this also applies with `-h` or the `proj` command,
    including values from `ROCKBOOKS_OPTIONS`. A directory value starting
    with `=` is also rejected, in any form, rather than creating a directory
    named `=DIR`: `OptionParser` passes `-o=DIR` as `=DIR`, and the forms
    cannot be told apart. Write `-o DIR`, `-oDIR`, or `--output_dir=DIR`, or
    `./=NAME` for a directory whose name starts with `=`.
  * Removed the interactive shell's `$filter` global, which filtered the
    journal and by-date/by-amount transaction reports (but not the balance
    sheet, income statement, or account reports) for the `rep[orts]` and
    `w[rite_reports]` commands. Also removed the `filter` parameters of
    `BookSet#all_reports`, `BookSetReporter.new`, `JournalData.new`,
    `MultidocTxnReportData.new`, and `JournalReport.new`, the
    `JournalData#filter` and `BookSetReporter#filter` readers, the
    `BookSet::FILTERS` alias for `JournalEntryFilters`, and the shell's bare
    `JournalEntryFilters` helpers (`year`, `month`, `account_code`, etc.).
    No report accepts a filter any more; in the shell, the helpers can still
    filter entries directly, e.g.
    `JournalEntryFilters.filter(book_set.all_entries,
    JournalEntryFilters.year(2024))`. Passing the old
    extra `filter` argument to any of these methods now raises
    `ArgumentError`.
  * `BookSetReporter#progress_bar` is now created by each `generate` call
    (so a reporter can run again after a failure) and is `nil` before the
    first one.
  * `BsIsData#bal_sheet_data` now includes
    `sections[:equity][:current_period_retained_earnings]`, and
    `sections[:equity][:total]` includes that amount, so it no longer equals the
    sum of `sections[:equity][:acct_totals]` when net income is non-zero.
    `bal_sheet_data[:grand_total]` (`Assets - (Liabilities + Equity)`) is
    therefore `0` for valid books, rather than the period's net income, and is
    no longer shown in the balance sheet report. The section hashes returned by
    `bal_sheet_data`, `inc_stat_data`, and `section_data` (and their
    `:acct_totals` hashes), as well as `journals_acct_totals`, are now frozen.
    Note that `section_data(:equity)` returns the equity accounts only, without
    the current period retained earnings.
  * Monetary amounts are now `BigDecimal`:
    * Journal entries must balance exactly, with no `.round(4)` float tolerance.
      Since journal amounts are now limited to whole cents (see below), any
      remaining imbalance raises `TransactionNotBalancedError`.
    * Amounts with more than 2 decimal places (e.g., `1.005`) are rejected with
      a parse error, since USD amounts are only added and negated and fractional
      cents can only be data entry errors. Trailing zeros (e.g., `1.250`) are
      still accepted.
    * YAML dumps (e.g., `Journal#to_yaml`) now contain `!ruby/object:BigDecimal`
      amounts, so `YAML.safe_load` / `YAML.load` must include `BigDecimal` in
      `permitted_classes`. Older dumps with `Float` amounts still load and are
      converted to `BigDecimal` by `AcctAmount`.
    * JSON output (`Journal#to_json`) now serializes entries as JSON objects
      (previously each entry was an opaque `Struct#to_s` string), with dates as
      `YYYY-MM-DD` strings and amounts as exact decimal strings such as
      `"12.34"` rather than as numbers.
    * Report data hashes (e.g., from `BsIsData`, `JournalData`) now contain
      `BigDecimal` amounts, which the `json` library serializes as strings in
      scientific notation (e.g., `"0.13e5"`) rather than as numbers. Use
      `RockBooks.format_amount` (or `BigDecimal#to_s('F')`) to produce plain
      decimal strings.
    * Zero amounts are formatted as `0.00` in reports; previously a negated zero
      (e.g., a `0.00` transaction's amount on the journal's main account) could
      print as `-0.00`.
    * Likewise, `inspect`, `p`, and `pp` output of `AcctAmount`s and journal
      entries (e.g., from the shell's `aaa` command) shows amounts in
      `BigDecimal` notation, such as `amount=-0.1234e2` for `-12.34`.
    * Journal amounts must be plain decimal numbers (optional sign, digits,
      optional decimal point and digits). Exponent (`1e2`), underscore
      (`1_000`), hexadecimal (`0x10`), and leading- or trailing-point (`.5`,
      `5.`) forms are now rejected. All of these except `5.` were previously
      accepted by `Float()` on every supported Ruby, and `5.` was accepted on
      Ruby 3.4 and later.
  * Adds a runtime dependency on `bigdecimal ~> 3.1` (the range compatible with
    `prawn`'s `ttfunk` dependency). If no `bigdecimal` is active yet when
    `rock_books` is loaded, it activates `~> 3.1` explicitly (when installed),
    so that loading without Bundler works. If only `bigdecimal` 4.x is
    installed, it is used instead, and only loading `prawn` fails. Because that
    activation happens when any RockBooks file is first required (not only
    report or PDF code), a host program that loads RockBooks without Bundler
    before activating `bigdecimal` itself is then limited to `~> 3.1`; a later
    `gem 'bigdecimal', '>= 4'` raises `Gem::LoadError`. Such programs should use
    Bundler, or activate their `bigdecimal` before requiring RockBooks. A
    program that has already activated `bigdecimal` 4.x can still require
    individual non-report files (e.g., `rock_books/documents/journal`), but
    anything that loads `prawn`, including `require 'rock_books'` itself, will
    fail with a version conflict.
  * Programmatic callers passing `Float` amounts (e.g., to `AcctAmount.new`) get
    the Float's shortest decimal representation, including any binary error it
    already has (`0.1 + 0.2` becomes `0.30000000000000004`); pass `String`,
    `Integer`, or `BigDecimal` amounts for exact values.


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

