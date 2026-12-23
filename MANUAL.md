# RockBooks Manual

[[return to README](README.md)]


| Note: |
| ---- |
| See also the [README.md file](README.md) for an overview of high level concepts. |


### Getting Started

Install the RockBooks software:

`gem install rock_books`

It is recommended that you create a directory structure such as this:

```
├── 2021-xyz-inc
│   ├── invoices
│   ├── receipts
│   ├── references
│   ├── rockbooks-inputs
│   ├── rockbooks-reports
│   ├── statements
│   └── worksheets
```

The directory tree will contain your data for a given entity for a single
reporting period (probably a year).

Here are the subdirectories:

* `rockbooks-inputs` - all plain-text input documents (chart of accounts,
  journals). Override with `-i`/`--input`, which also accepts a single
  canonical `.json`, `.yaml`, or `.yml` input file.
* `rockbooks-reports` - all generated reports and web content. By default, only
  HTML (`html`) is written; use `-f`/`--format` (e.g.
  `rock_books -f html,pdf,txt w` or `rock_books -f html,json w`) or
  `ROCKBOOKS_OPTIONS` to select other formats (`pdf`, `txt`, `json`, `yaml`).
  RockBooks overwrites reports each time it writes them, but never deletes any.
  Reports for accounts or journals that you have since removed therefore stay
  in this directory, and formats not chosen in a run keep their old files from
  earlier runs (including `html/index.html` after a run that does not select
  HTML). To keep only current reports (for example, before zipping the
  directory for your accountant), delete this directory before writing reports.
* `rockbooks-exports` - default output directory for `export_data` (`exp`) when
  no explicit destination is given (created only when you run `exp`, keeping
  exported input data separate from `rockbooks-reports`).
* `receipts` - receipts and invoices from vendors
* `invoices` - sales invoices (not invoices from vendors)
* `statements` - downloaded statements from financial institutions, etc.
* `worksheets` - supporting worksheets (e.g. for mileage allowances, meals and
  incidental allowances)

The last four can contain your non-RockBooks specific files that you would
normally keep anyway. These directories will be offered by the reports home page
web interface merely to navigate the filesystem, with links to view the files
using the default application for that file type. Receipts and invoices are
handled specially though -- you can specify a receipt or invoice filespec in a
journal and its file will be linked to in the corresponding report transaction.
In the Receipts report, receipts specified are checked for existence, and
existing receipts files are checked for references in the journals; in the
future we hope to do so for invoices as well.

Feel free to organize your files in subdirectories of these directories in
whatever way makes sense to you. I have subdirectories of `receipts` for each
month (`01`, `02` ... `12`).

In addition to the directories listed above, feel free to create other
directories to organize your data. For example, you might want a `govt`
directory for documents relating to business registration and licensing.
Although there is no dedicated button for these additional directories on the
data home page, you will be able to navigate to it with the
`Browse All Data Files` button.


### Version Control

Tracking your data directory tree with version control software such as `git` is
_highly_ recommended because it provides:

* free cloud backup in a private repository with Github, Gitlab, and/or
  Bitbucket
* an audit trail with human readable diffs
* manageable collaboration


### Chart of Accounts

You will need a chart of accounts in the `rockbooks-inputs` directory. A sample
chart of accounts is provided in the sample data (see
[sample_data/minimal/rockbooks-inputs/2018-xyz-chart-of-accounts.txt](sample_data/minimal/rockbooks-inputs/2018-xyz-chart-of-accounts.txt)).


### Journals

You will need journals. Usually there would be one journal per external
financial institution account, such as checking and credit card accounts.
Samples have been provided in the sample_data/minimal/rockbooks-inputs directory
of the gem:

* [Checking](sample_data/minimal/rockbooks-inputs/2018-xyz-checking-journal.txt)
* [Credit Card](sample_data/minimal/rockbooks-inputs/2018-xyz-visa-journal.txt)


### General Journal

The general journal is a special journal that is not associated with any
particular account. One use of the general journal is for entering the balances
of the assets, liabilities, and equity accounts at the beginning of the
reporting period (usually a year). A sample general journal is at
[sample_data/minimal/rockbooks-inputs/2018-xyz-general-journal.txt](sample_data/minimal/rockbooks-inputs/2018-xyz-general-journal.txt).

To enter beginning balances, record a single entry dated the first day of the
reporting period. For example, in a general journal whose `@date_prefix` is
`2018-`:

```
01-01  ck.hsbc  5000.00  cc.hsbc.visa  -800.00  own.equity  -1000.00  ret.earn  -3200.00
Beginning balances
```

Debits are positive and credits are negative, so assets are normally positive,
and liabilities and equity negative. As with any entry, the amounts must add up
to zero. If you are copying the balances from the previous period's balance
sheet, reverse the signs of the liabilities and equity, and add the "Current
Period Retained Earnings (Tentative)" amount, if any, to retained earnings.
Income and expense accounts start each period at zero, so omit them.

The reports will show this entry as a transaction on that day; the description
distinguishes it from the period's activity.

The general journal is a special case of journal because transactions in it do
not have an implied account (e.g. the checking account for a checking account
journal); both sides of the transaction need to be explicitly specified. This is
its strength and purpose; it is intended to be used where a transaction would
not fit in a regular journal.


### Terminology Usage

* _data file_ - a RockBooks input data file, which is a text file with the
  extension `.txt`

* _document_ - a RockBooks logical document such as a chart of accounts, a
  journal, etc., usually containing information parsed from a data file

* _input records_ - repeating records appropriate to the document type, i.e.
  accounts for the chart of accounts and transactions for journals

* _document properties_ - per document properties such as title, account;
  property names are preceded by `@` and initialized like this:
  `@account_code: ck_abc`.


### Input Data File Format

#### Plain Text

Input data files are plain text files. We recommend using a text editor and
_not_ a word processor for them. If you don't already have a favorite text
editor, some excellent graphical text editors are
[VS Code](https://code.visualstudio.com/), [Atom](https://atom.io/), and
[Brackets](http://brackets.io/).

Fields are space separated; any number of spaces can be used.

#### Comment Lines

Lines beginning with `#` will be ignored when the input data is parsed.
Therefore, comment lines will not be included in the generated reports. Comment
lines are useful for explanations that are too verbose for the reports, but that
should be available for deeper research. An example might be several lines of
explanatory notes about an unusual transaction.


#### Document Properties

Data lines that contain the value of document properties,
as opposed to input records, will be expressed as lines beginning with `@`:

```
@doc_type: journal
@title: ABC Bank Checking Account Disbursements Journal
@short_name: ck_abc
@account_code: ck_abc
```

Every journal must include `@doc_type`, `@title`, and a unique `@short_name`
(starting with an ASCII letter, digit, or underscore, containing only ASCII
letters, digits, underscores, hyphens, and periods, and not matching a built-in
report name, ignoring letter case). Every document header directive other than
`@date_prefix:` (`@doc_type`, `@title`, `@entity`, `@start_date`, `@end_date`
in the chart of accounts; `@doc_type`, `@title`, `@short_name`,
`@account_code`, `@debit_or_credit` in journals) may appear only once and must
come before any accounts or entries. Lines matching `@<name>:` (starting with a
letter or underscore) are parsed as directives; unknown directives raise an
error. In journals, so do lines that start with the name of a journal directive
but lack either the colon or the `@` (e.g. `@date_prefix 2021-` or
`account_code: ck_abc`). The exception is `title:` without the `@`, which is
accepted as description text. A `date_prefix` line is an error even if it lacks
both (e.g. `date_prefix 2021-`), as are common misspellings of it, since the
entries after it would otherwise get the wrong dates.

The `@doc_type` must be exactly `chart_of_accounts`, `journal`, or
`general_journal`. A `.txt` file in the input directory with any other type, or
with a malformed `@doc_type` line (e.g. `@doc_type journal`,
`@doctype: journal`, or `doc_type: journal`), is an error. A `.txt` file with no
such line, such as a file of notes, is ignored.

Common misspellings of `@doc_type` (e.g. `@doc-type`, `@doc_typ`, or
`@document_type`) are also errors, in notes as well as in journals and the chart
of accounts, and even if the line is indented. If your notes must have a line
that begins with one of these, or with `doc_type:`, begin the line with `#`, or
give the file an extension other than `.txt`.

Not all misspellings are detected, e.g. those without the `@`, such as
`doctype: journal`, or less similar ones, such as `@doc: journal`. A file whose
only `@doc_type` line is written that way is ignored.

All `.txt` files in the input directory must be UTF-8 (or plain ASCII) text. If
any are not, only those files are reported, and the others are not checked until
that is corrected.

#### Input Records

Input records are records of a type appropriate to the document:

* chart of accounts - each account
* journals - each transaction

Input records are, in general, entered into the text files after all properties.
One exception is that the `@date_prefix` is often specified in multiple places
in the journal, usually with a new month (e.g. `@date_prefix: 2021-11-`).



Data lines will contain fields that an be separated with an arbitrary number of
spaces, e.g.:

```
2021-05-18   123.45   supplies 
```

In journals, all entries will begin with dates, and all dates begin with
numerals, so the presence of a numeral in the first column will be interpreted
as the beginning of a new transaction (entry). Any lines following it not
beginning with a `#`, a number, or a directive (`@<name>:`, or a malformed one;
see [Document Properties](#document-properties)) are attached to the
transaction: `Receipt:` lines are stored in the entry's receipts list (blank
`Receipt:` lines are ignored) and rendered after the description in reports,
and all other lines form the textual description.

In order to make the entry of dates more convenient, journals support a
`@date_prefix` property that is prepended to shortened dates. For example, if
this prefix contains `2021-`, then shortened dates such as `05-29` become
`2021-05-29` (full `YYYY-MM-DD` dates are accepted as-is and are not prefixed
again). So, for example, a journal might contain the following lines:

```
@date_prefix: 2021-
# ...more lines...
05-29   37.50   ofc.spls
05-30   22.20   tr.taxi
```

All date strings must use the format `YYYY-MM-DD`, because that's what will be
expected by the application when it converts the date strings into numeric
dates.

Amounts are plain decimal numbers (an optional sign, digits, and an optional
decimal point followed by digits) in whole cents, such as `123.45`, `37.5`,
`-495.00`, or `1.250`. Amounts with fractional cents (e.g. `1.005`) are rejected
as data entry errors, as are exponent (`1e2`), underscore (`1_000`), and
hexadecimal (`0x10`) forms. Each transaction's amounts must balance exactly.



### Chart of Accounts

Pretty much everything in this application assumes the presence of a chart of
accounts listing the accounts, including their codes, types, and names.

You'll need to provide a chart of accounts file whose header includes all of the
following properties:

```
@doc_type: chart_of_accounts
@title: Chart of Accounts - 2018
@entity: XYZ Consulting, Inc.
@start_date: 2018-01-01
@end_date: 2018-12-31
```

The entity is the name of the business the books are for, and the start and end
dates are those of the reporting period. The start date may not be later than
the end date, and every journal entry must fall within the period.

This file should contain the accounts
that will be used. Each account should contain the following fields:

| Property Name | Description |
| ------------- | ------------- |
| code          | a short string with which to identify an account, e.g. `ret.earn` for retained earnings
| type          | `asset`, `liability`, `equity`, `income`, or `expense` (any capitalization), or legacy single letters `A`, `L`, `O`, `I`, `E`. |
| name          | a longer more descriptive name, used in reports, so no more than 30 or so characters long
  

So, the chart of accounts data might include the following accounts:

```
ck.xyz       A   XYZ Bank Checking Account
loan.owner   L   Loan Payable to Owner
o.equity     O   Owner's Equity
sls.cons     I   Consulting Sales
tr.airfare   E   Travel - Air Fare
```

Although hyphens and underscores are typically used to logically separate string
fragments, we recommend periods; they're much easier to type, and you'll be
doing a _lot_ of typing.

Account codes may contain only letters, digits, underscores, hyphens, and
periods. Each account code must be unique within the chart of accounts; a
repeated code is rejected with an error.

There is no maximum length for account codes, and reports will automatically
align based on the longest account code. However, keep in mind that you will
need to type these codes, and they will consume valuable horizontal space in
reports.

For clarity, it is recommended that all accounts for each of the five account
types be grouped together. That is, list all the assets first, then all the
liabilities, etc.


### Journals

There is no particular restriction on what journals should be used, or which
transactions should go in which journal. Do whatever makes the most sense in the
context of your entity's financial activities. Each journal is merely an entry
point for data into the ultimate list of transactions used to arrive at account
balances. You could even (theoretically) have multiple journals for the same
bank account, such as one per quarter or month, if that made them more
manageable for you.

Here are some examples of possible journals:

* a checking account
* a credit card account
* a Paypal account
* sales (all sales, or 1 journal per client)
* a loan to/from shareholder/owner account

Each journal data file needs to contain `@doc_type`, `@title`, and a unique
`@short_name` (see Document Properties above), for example:

```
@doc_type: journal
@title: PayPal Account Journal
@short_name: paypal
```

Also, every regular (non-general) journal must identify the code of the account
the journal represents (even if it has no entries yet). So for example, if it
is a journal of a PayPal account whose code is `paypal`, include:

`@account_code: paypal`

If a regular journal entry references the journal's own `@account_code`,
RockBooks still loads it (the amounts net out) and prints a warning to stderr.

For your convenience, when entering transactions in a journal (but _not_ a
_general_ journal), you may enter all numbers going in the direction natural for
that journal as positive numbers.

For example, a _Cash Disbursements Journal_ (something like a check register)
for an account that has more outgoing than incoming transactions, may contain a
transaction like this:

```
05-29   37.50   ofc.spls
```

There may be many transactions in your journal, and it would be cumbersome to
have to type minus signs in front of all of them if they were credits.

Because of this, the program allows you to configure each journal as to the
direction (debit or credit) of the transaction. This is done with the
`@debit_or_credit` property.

For an asset journal whose numbers will be crediting the main account
(e.g. a cash disbursements journal whose entries will primarily be crediting
the cash account), you would set the property to `debit`:

```
@debit_or_credit: debit
```

The value must be either `debit` or `credit`. If the property is omitted, the
direction of the journal's account (`@account_code`) in the chart of accounts is
used.


#### General Journal

Since the general journal is a special form of journal that does not have a
primary account (it must not specify `@account_code` or `@debit_or_credit`),
debits and credits need to be specified literally as account code/amount pairs,
where positive numbers will result in debits, and negative numbers will result
in credits, e.g.:

```
03-10   tr.perdiem.mi   495.00   loan.to.sh  -495.00
Per Diem allowance for conference trip
```


### JSON and YAML Inputs and Exporting (`export_data`)

In addition to a directory of `.txt` files, RockBooks can export and load
canonical JSON and YAML input files (`rockbooks_format_version: 1`) with no
Ruby-specific YAML tags. Two input content kinds are supported:

* **`documents` (default):** lossless document representation preserving each
  document's `text_file_name` and ordered `items` (accounts/entries interleaved
  with comment and blank-line text blocks). Exporting to `documents` and
  regenerating `.txt` files preserves your comments and formatting.
* **`data`:** pure accounting data only (`accounts` and `entries`, without
  `text_file_name` or comment/spacing text blocks), convenient for scripts and
  external tools.

#### Loading JSON or YAML Inputs

Pass a `.json`, `.yaml`, or `.yml` file to `-i` / `--input` with any command:

```
rock_books -i books.json check
rock_books --input books.yaml -f html,json w
```

Note: `"content": "results"` files produced by `write_reports` (`reports.json`
and `reports.yaml`) are report outputs and are rejected by `-i`/`--input`.

#### Exporting Data (`export_data` / `exp`)

Use `export_data` (or its short alias `exp`) to export the loaded books as
`json`, `yaml`, or regenerated `txt` files (use `yaml`, not `yml`, as the
format name):

```
exp FORMAT [DESTINATION]
```

* **Default destinations:** when `DESTINATION` is omitted, exports go under
  `./rockbooks-exports/` (separate from `./rockbooks-reports/`):
  * `rock_books exp json` -> `./rockbooks-exports/json/documents.json`
  * `rock_books --content data exp yaml` -> `./rockbooks-exports/yaml/data.yaml`
  * `rock_books exp txt` -> `./rockbooks-exports/txt/`
* **Explicit destinations and stdout:** pass a file path for `json`/`yaml`, a
  directory path for `txt`, or `'-'` (for `json`/`yaml` only) to write to
  standard output without creating any directories:
  ```
  rock_books exp json books.json
  rock_books exp json - | jq '.journals | length'
  rock_books -i books.yaml --default_spacing true exp txt regenerated-inputs/
  ```
* **Format-specific options:** `--content documents|data` applies only to
  `json` and `yaml` exports; `--default_spacing BOOLEAN` (inserting blank
  lines when documents have no comment/spacing text blocks, such as after
  loading a `data` file) applies only to `txt` exports. Mixing them on the
  command line is rejected as an error.
* **Interactive shell:** pass keyword options directly, e.g.
  `exp :json, 'books.json', content: 'data'`, `exp :json, '-'`, or
  `exp :txt, 'out-txt', default_spacing: true`. File and directory exports
  return the written path(s); `'-'` writes to stdout and returns `nil`.
* **Safety and receipts:** from the command line, `exp` does not require a
  receipts directory, ignores `-f`/`--format`, and refuses to overwrite the
  `-i`/`--input` file, directory, or member files.

