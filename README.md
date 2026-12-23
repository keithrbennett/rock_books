# RockBooks
### A simple but useful free and open source accounting application for very small entities [[link]](https://github.com/keithrbennett/rock_books).
#### Sponsored and Written by [Keith Bennett](https://github.com/keithrbennett) of [Bennett Business Solutions, Inc.](https://www.bbs-software.com)

| Other documentation files: |
| ---- |
| * [MANUAL.md](MANUAL.md) - more detailed information about RockBooks usage, especially setting up the data directory and inputting data. |
| * [REPORTS.md](REPORTS.md) - viewing the generated reports |
| * [RELEASE_NOTES.md](RELEASE_NOTES.md) |

The generated reports and supporting files can be submitted in the form of a zip
file to an accountant, _who does not need any special software_ to view
them...only a web browser.

A supreme goal of this project is to give _you_ control over your data. Want to
serialize it to YAML or JSON, or manipulate it in your custom code? No problem!

After entering the data in input files, a single command validates the input and
generates the reports and home page. By default, HTML reports and a
`rockbooks-reports/html/index.html` file are generated, linking to the reports,
input documents, receipts, invoices, statements, worksheets, etc., in a unified
interface. PDF, plain-text, JSON, and YAML reports can also be requested with
`-f`/`--format` (for example, `rock_books -f html,pdf,txt,json w`). This
`index.html` is for viewing
on your own computer, either by opening the file directly or by using a local
web server started in the data directory, which limits browsing to that
directory tree (and the targets of any symbolic links in it). See the security
warning in [REPORTS.md](REPORTS.md) for the risks of each. Here is an example
page:

![sample RockBooks data home page](assets/doc-images/sample-index-html.png "Sample RockBooks Data Home Page")

#### How RockBooks Is Different

Mainstream accounting packages like QuickBooks have lots of bells and whistles,
but are opinionated and not customizable; if you want to use your data _your_
way, or do something differently, you're out of luck.

RockBooks is different in many ways.

The software is in the form of Ruby classes and objects that can be incorporated
into your own code for your own customizations. The data is available to
programmers as Ruby objects (and therefore JSON, YAML, etc.) In addition,
RockBooks could be used as an engine with alternate pluggable UI's. Feel free to
write a web app for inputting the data!

Rather than hiding accounting concepts from the user, RockBooks embraces and
exposes them. There is no attempt to hide the traditional double entry
bookkeeping system, with debits and credits. Accounting terminology is used
throughout (e.g. "chart of accounts" and "journals"). Some understanding of
accounting or bookkeeping principles is helpful but not absolutely necessary.

To simplify its implementation, RockBooks assumes some conventions:

* Input documents (chart of accounts, journals) are assumed to be in the
  `rockbooks-inputs` directory (or in a canonical `.json`, `.yaml`, or `.yml`
  file passed with `-i`/`--input`).

* The following directories are assumed to contain the appropriate content, or
  nothing at all. They are simply presented on the reports web page as
  directories in the filesystem, so you can feel free to organize files in
  subdirectories as you see fit:

  * `receipts` - receipts documenting expenses & other transactions
  * `invoices` - sales/services invoices
  * `statements` - statements from banks, etc.
  * `worksheets` - spreadsheets, etc., e.g. mileage and per diem calculations
  
#### Supported Operating Systems

At this time, RockBooks is tested only on Mac OS and Linux. However, it will
probably work fine on Windows.

#### Text Files as Input

Instead of a web interface, data input is done in plain text files. This isn't
as fancy but has the following advantages:

* Data can be tracked in git or other version control software, offering a
  readable and easily accessible audit trail, manageable collaboration, with
  free cloud backup including history with Github, Gitlab, Bitbucket, etc.

* Text notes of arbitrary length can be included in input files, and included or
  excluded in reports. This can be useful, for example, in explaining the
  context of a transaction more thoroughly than could be done in a conventional
  accounting application. This can be helpful to accountants, auditors, etc.,
  saving the time, and you money, and can demonstrate your helpfulness and
  transparency.

* Data will be longer lived, as it is readable and printable without any special
  software.

* Users can use their favorite text editors.

* All data entry can be done without moving the hands away from the keyboard
  (assuming the editor software supports it, as does `vim`).


#### The Accounting Period

There is no handling of end of year closings or the like; the entire set of data
in the input files is considered included in the reporting period when
generating the reports. Therefore, the best approach is to create a new data set
for each year. The chart of accounts and journal files can be copied from the
previous year and modified as necessary. Because income and expense accounts are
not closed out, the balance sheet shows the period's net income in the equity
section as a "Current Period Retained Earnings (Tentative)" line (omitted when
zero), so that assets equal liabilities plus equity.

#### RockBooks Help Text

```
Command Line Switches:           [rock-books version x.y.z at https://github.com/keithrbennett/rock_books]

-e, --extra_output_line BOOLEAN  separate transactions with a blank line, default: true
-f, --format FORMATS             output formats (html, pdf, txt, json, yaml, or clear), repeatable, default: html
-h, --help                       show this help
-i, --input PATH                 input directory (.txt) or .json/.yaml/.yml file, default: './rockbooks-inputs'
-o, --output_dir DIR             output (reports) directory specification, default: './rockbooks-reports'
-r, --receipt_dir DIR            receipts directory, default: './receipts'
-s, --shell                      run in shell mode
-v, --verbose BOOLEAN            verbose mode, default: false
    --content KIND               export_data content kind (documents or data), default: documents
    --default_spacing BOOLEAN    add blank lines in export_data txt output when no comments/spacing, default: false
    --receipts BOOLEAN           include or disable receipt reporting and validation, default: true

BOOLEAN values: true, t, yes, y, + for true; false, f, no, n, - for false.

Commands:

rec[eipts]                - receipts: a/:a all, m/:m missing, e/:e existing, u/:u unused, x/:x errors
rep[orts]                 - return an OpenStruct containing all reports (interactive shell mode only)
w[rite_reports]           - write reports to the output directory (see -o, -f; shell accepts formats)
exp[ort_data]             - export inputs: exp FORMAT [DEST] (json, yaml, txt; '-' for json/yaml stdout)
c[hart_of_accounts]       - chart of accounts
che[ck]                   - check the input files, reporting all errors, without writing reports
h[elp]                    - prints this help
jo[urnals]                - list of the journals' short names
proj[ect_page]            - prints the RockBooks Github project page URL
rel[oad_data]             - reload data from input files
q[uit]                    - exits this program (interactive shell mode only) (see also 'x')
x[it]                     - exits this program (interactive shell mode only) (see also 'q')

When in interactive shell mode:
* use quotes for string parameters such as method names.
* for pry commands, use prefix `%`.
```

#### Checking the Input Files

The `check` command validates the chart of accounts and journals without writing
any reports, so it is a quick way to verify your edits:

```
rock_books check
```

It reports all the errors it finds, not just the first, with their file names
and, where applicable, line numbers. If there are any, the messages are written
to standard error and the exit code is nonzero. All commands that read the input
files report errors in this way.

`check` ignores receipts; use `rock_books receipts x` to find missing and
unused receipts. Run from the command line, it does not need a receipts
directory. Starting the shell does, though, unless `--receipts false` is
specified.

#### Exporting and Converting Data (JSON, YAML, and Text)

You can export your input books to canonical JSON, YAML, or regenerated plain
text with `export_data` (`exp`), and load `.json`, `.yaml`, or `.yml` files
directly with `-i`/`--input`:

```
# Export to ./rockbooks-exports/json/documents.json (preserves comments/spacing)
rock_books exp json

# Export pure accounting data (no comments/filenames) to a specific YAML file
rock_books --content data exp yaml books.yaml

# Stream JSON to stdout (e.g. for jq or scripts)
rock_books exp json -

# Regenerate plain-text files from JSON/YAML with readable default spacing
rock_books -i books.yaml --default_spacing true exp txt out-inputs/

# Validate or generate reports directly from a JSON or YAML input file
rock_books -i books.json check
rock_books -i books.json -f html,json w
```

See [MANUAL.md](MANUAL.md) for details on `export_data` and canonical input
files, and [REPORTS.md](REPORTS.md) for the `json`/`yaml` report output format
(`json/reports.json` and `yaml/reports.yaml`).

#### Rendering Markdown Notes (`mkdown2pdf`)

RockBooks also includes a standalone `mkdown2pdf` utility for rendering Markdown
(`.md`) files—such as notes in `worksheets/`—into PDF and/or HTML without
requiring external tools like Pandoc or Chrome:

```
# Render changed .md files to PDF alongside sources
mkdown2pdf worksheets/

# Render HTML only
mkdown2pdf --html worksheets/notes.md

# Mirror both PDF and HTML into rendered/
mkdown2pdf --both -o rendered/ worksheets/

# Re-render even if outputs are up-to-date
mkdown2pdf --force worksheets/
```

Run `mkdown2pdf --help` for all options. Note: PDF output uses built-in PDF
fonts (Windows-1252 character set); use `--html` if you need full Unicode/emoji
rendering.

----

## What RockBooks Is Not

As a product written by a single developer in his spare time, RockBooks lacks
many conveniences of traditional accounting software programs, such as:

* Import of data from financial institutions
* On the fly data validation
* Data entry conveniences such as drop down selection lists for data such as
  accounts
* Tracking of receivables and payables (other than generating the standard
  report set)
* Aggregation of sub-accounts, such as aggregating separate receivable accounts
  for each client
* Fancy reporting and graphing -- however, RockBooks' bringing links to all the
  entity's documentation and output into a single web page may well be more
  useful


## Installation

RockBooks requires Ruby 3.3 or later.

    $ gem install rock_books

## Contributing

Bug reports and pull requests are welcome on GitHub at
<https://github.com/keithrbennett/rock_books>.

After cloning, run `bin/setup` to install the dependencies, and
`bin/setup-hooks` to run RuboCop and the tests before each commit. The tests
skip the specs that build and install the gem, which CI runs for pull requests
and pushes to `main`. If your change affects packaging (the gemspec, the
executables, or which files the gem includes), run them too, with
`PACKAGING=1 bundle exec rspec`.

[RELEASING.md](https://github.com/keithrbennett/rock_books/blob/main/RELEASING.md)
describes how to release a new version.


## License

The gem is available as open source under the terms of the
[Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0) (see
[LICENSE.txt](LICENSE.txt)).
