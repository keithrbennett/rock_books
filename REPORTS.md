# Viewing the RockBooks Generated Reports

[[return to README](README.md)]

[Note to Accountants: Your client may send their tax information to you in the
form of a zip file. In order for the web links to work, it is necessary to unzip
this file onto your system. (That is, it is not enough to just click into the
zip file in a file explorer.)]

## Viewing the Data

By default, RockBooks generates HTML reports and the home page
`rockbooks-reports/html/index.html`. To view the generated reports and their
supporting documents, open `rockbooks-reports/html/index.html` (if `html` was
not requested with `-f`/`--format`, `index.html` is not generated and you can
open files directly in `rockbooks-reports/pdf`, `txt`, `json`, or `yaml`).
Using a file explorer (e.g. _Explorer_ on Windows or _Finder_ on Mac) you can
double-click `rockbooks-reports`, then double-click `html`, then double-click
`index.html`. This should bring up a page looking something like this:

![sample RockBooks data home page](assets/doc-images/sample-index-html.png "Sample RockBooks Data Home Page")

## ! Important Security Warning !

The generated HTML files are intended for local and individual use only.

When you open them as local files (with a `file://` address), your browser can
go up from the data directory to the rest of your file system. This is how
browsers treat local files, and RockBooks cannot prevent it. Therefore, _when
sharing your screen, do not browse above the data directory, and do not give
others control._

To give others access to your files safely, send them only the data files, most
conveniently in the form of a zip file.

### Confining the Browser to the Data Directory

If you would rather not be able to browse above the data directory, you can view
the reports using a web server running on your own computer. For example, if you
have Python 3, run this in a terminal, in the data directory (the one containing
`rockbooks-reports`):

```
python3 -m http.server --bind 127.0.0.1
```

(On Windows, you may need `py -m http.server --bind 127.0.0.1` instead.) Then
open <http://127.0.0.1:8000/rockbooks-reports/html/index.html>. If port 8000 is
already in use, add another port number, such as `8001`, to the end of the
command, and use it in the address.

The server provides only the files in the data directory tree, but that means
_all_ of them, including hidden ones such as a `.git` directory, and anything
outside the tree that a symbolic link in it points to. The `--bind 127.0.0.1`
option prevents other computers from connecting; do not omit it, and _do not put
your data directory on a web server that others can access._

While the server is running, other users and programs on your own computer can
read those files through it, without a password. Press Ctrl-C in the terminal to
stop it as soon as you are finished.

## Vertical Line Spacing

In order to make the transactions easier to differentiate from each other, an
extra new line is added to separate them. If you prefer not to have this extra
new line (for example, to print the reports to paper more compactly), you can
disable it using the `--extra_output_line false` (or `-e false`) command line
switch.

## Initially Submitted Data is Not Necessarily Final

When you initially submit your data to your accountant, he or she may offer
corrections and suggestions. Be prepared to regenerate the reports after making
any changes. It's easy to do; in a terminal, run `rock_books w` in the project
data directory (or `rock_books -f html,pdf,txt w` to include PDF and text copies
alongside HTML).

Assuming the accountant wants a zip file, in a terminal, run
`zip -r my-data.zip .` (although this would work, it's probably better to
specify the zip file in a different directory, e.g.
`zip -r ~/temp/my-data.zip .`, so that you don't include other backups in your
backup). Alternatively you could use a GUI application to do the same. (In order
to keep track of multiple versions of the data, I suggest including the
date/time in the filename, e.g. `2021-01-25_17-32-02_2020-bbs-data.zip`.)


## Supporting Documents

The "Supporting Documents" buttons merely link you to the corresponding
directories extracted from the zip file. The "Original Input Documents
(including Journals)" are the text files in which the client has recorded the
transactions.

## Invoices and Receipts

There are buttons with which you can navigate the invoices and receipts
directory trees (i.e. folders and subfolders). This can be useful, but the
reports should contain appropriate links to invoices and receipts
_per transaction_, and this might be how you prefer to view them.

## Beginning Account Balances

An account's beginning balance is recorded as a general journal entry on the
first day of the reporting period (usually January 1st), normally with a
description such as "Beginning balances". The reports therefore list it along
with that day's transactions, and include it in their totals.

## Report Output Formats (HTML, PDF, Text, JSON, and YAML)

The simplest and most productive way to view the data is opening its
`index.html` page in a web browser, so RockBooks writes HTML (`html`) only by
default. You can also generate PDF (`pdf`), plain-text (`txt`), JSON (`json`),
and YAML (`yaml`) reports with `-f`/`--format` (for example,
`rock_books -f html,pdf,txt w` or `rock_books -f html,json,yaml w`, or by
setting `ROCKBOOKS_OPTIONS`), or in the interactive shell by passing formats to
`w` (for example, `w :pdf`, `w 'html,json'`, or `w :json, :yaml`).

Unlike `html/`, `pdf/`, and `txt/` (which contain one file per report plus a
`single-account/` subdirectory), `json/` and `yaml/` each contain a single
whole-run file (`json/reports.json` and `yaml/reports.yaml`) with no
`single-account/` subdirectory. When `html` is generated in the same run,
`html/index.html` links directly to `../json/reports.json` and/or
`../yaml/reports.yaml`.

### JSON and YAML Report Format (`"content": "results"`)

`json/reports.json` and `yaml/reports.yaml` contain the same canonical data
structure (loading cleanly with `JSON.parse` or bare `YAML.safe_load`, with no
Ruby-specific YAML tags):

* Top-level keys: `rockbooks_format_version` (`1`), `content` (`"results"`),
  `chart_of_accounts`, `journals`, and `results`.
* `chart_of_accounts` and `journals` use the pure `"data"` input representation
  (`accounts` and `entries`, without `text_file_name` or comment/spacing text
  blocks).
* `results` contains:
  * `generated_at` (UTC ISO-8601 timestamp) and `rockbooks_version`
  * `expanded_entries` (all entries in journal order, each with its expanded
    `acct_amounts` postings using `account_code` and `amount`)
  * `account_totals` (chart-ordered `by_account` map and `grand_total`)
  * `journal_totals` (one object per journal in journal order, each with
    `short_name`, chart-ordered `by_account`, and `grand_total`)
  * `income_statement` (`income`, `expenses`, and `net_income`)
  * `balance_sheet` (`assets`, `liabilities`, `equity` including
    `current_period_retained_earnings`, and `grand_total`)
  * `receipts` (omitted when `--receipts false` is set): `missing`, `existing`,
    and `unused`, with `missing` and `existing` de-duplicated per `(receipt,
    journal)` pair.

**Amount and sign conventions:**

* All monetary values are exact decimal strings with two decimal places (e.g.
  `"123.45"`, `"-495.00"`, `"0.00"` — never floating-point numbers and never
  `"-0.00"`).
* `expanded_entries[].acct_amounts`, `account_totals`, and `journal_totals` use
  **raw double-entry debit/credit signs**: debits are positive and credits are
  negative (so asset and expense balances are typically positive, while
  liability, equity, and income balances are typically negative).
* `income_statement` and `balance_sheet` use **statement presentation signs**
  matching the HTML, PDF, and text financial statements: income, expenses,
  assets, liabilities, and equity are shown with normal positive balances,
  `net_income = income.total - expenses.total`, and
  `balance_sheet.equity.total` includes `current_period_retained_earnings` so
  that `assets.total == liabilities.total + equity.total`.

`"content": "results"` files are report outputs, not input files, so
`-i`/`--input` does not load them. To export canonical input files that can be
loaded back into RockBooks, use `rock_books exp json` or `rock_books exp yaml`
(see [MANUAL.md](MANUAL.md)).

## Browsing the Files

If you want to view files _in addition to_ those already available with other
buttons, you can click the `Browse` button next to `Browse All Data Files` at
the bottom of the home page. This will display a listing of the data directory
from its top. Here is a sample RockBooks data directory tree:

```
├── govt
├── invoices
├── misc
├── receipts
│   ├── 01
│   ├── 02
│   ├── 03
│   ├── 04
│   ├── 05
│   ├── 06
│   ├── 07
│   ├── 08
│   ├── 09
│   ├── 10
│   ├── 11
│   └── 12
├── rockbooks-inputs
├── rockbooks-reports
│   ├── html
│   │   └── single-account
│   ├── json
│   │   └── reports.json
│   ├── pdf
│   │   └── single-account
│   ├── txt
│   │   └── single-account
│   └── yaml
│       └── reports.yaml
├── statements
│   ├── pnc-checking
│   ├── pnc-visa
│   └── southwest-visa
└── worksheets
```

Only subdirectories for the selected formats are created under
`rockbooks-reports` (`html/` by default; `pdf/`, `txt/`, `json/`, and `yaml/`
when requested with `-f`/`--format`).

As an example of a useful directory that is not accessible via the other
buttons, you can see a `govt` directory. This might be where the client has
stored documents relating to business registration, licenses, etc.
