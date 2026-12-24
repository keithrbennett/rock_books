# Agent Prompt: Convert a Credit Card CSV to a RockBooks Journal

Use the Ruby scripts in `scripts/examples/automation/` to convert a bank or
credit-card CSV export into a RockBooks plain-text journal (`.txt`) with full
`YYYY-MM-DD` dates. Read `scripts/examples/automation/README.md` first for
script options and YAML rules syntax.

## Inputs to Gather Before Running

Confirm or infer these paths and values from the user or repository before
running any scripts (ask if any required item is missing or ambiguous):

- **CSV file (required):** `<path/to/YYYY-account.csv>`
- **Output journal file (required):**
  `<path/to/rockbooks-inputs/YYYY-account.txt>`
- **Chart of accounts (recommended):**
  `<path/to/rockbooks-inputs/*chart-of-accounts*.txt>` (or `.json`/`.yaml`)
- **YAML payee rules file (optional):** `<path/to/payee-rules.yaml>`
- **Prior-year CSV + journal pair (optional, if bootstrapping rules):**
  `<path/to/prior.csv>` and `<path/to/prior.txt>`
- **Receipts directory (optional):** `<path/to/receipts>`
- **Journal header metadata (required):**
  - `@account_code` (e.g. `cc.visa`)
  - `@short_name` (e.g. `visa`)
  - `@title` (e.g. `Visa Journal - 2026`)
  - `@debit_or_credit` (default `debit`: charges positive, refunds negative)
- **Statement closing day (optional):** e.g. `21`, or omit to group by month

## Step-by-Step Script Execution Order

Do **not** transcribe CSV rows into `.txt` by hand. Run the scripts in this
exact sequence:

### Step 1: Bootstrap YAML Payee Rules (Only If Needed)

**When to run:** You do not yet have a YAML payee-rules file, and you have a
prior year's CSV and completed `.txt` journal. Otherwise skip to Step 2.

```bash
ruby scripts/examples/automation/extract_payee_rules.rb \
  --csv <prior.csv> \
  --journal <prior.txt> \
  --output <payee-rules.yaml> \
  [--chart <prior-chart.txt>]
```

Inspect `<payee-rules.yaml>` before continuing:

- Resolve every vendor under `conflicts` (pick one consistent `account_code`,
  move it into `exact` or `patterns`, and delete `conflicts`). Ask the user if
  the right account is unclear.
- Move any one-off or multi-purpose marketplace vendors into `always_review`
  (or remove one-off entries) so they are not blindly auto-categorized.
- `extract_payee_rules.rb` does not store descriptions (since most journal
  descriptions are transaction-specific); you may optionally add a generic
  `description:` by hand only for recurring subscriptions.

### Step 2: Extract CSV Into Staging JSON (Always Run)

**When to run:** Always, as the first step for the new CSV. Write the staging
JSON to `/tmp` or another path outside tracked repo files.

```bash
ruby scripts/examples/automation/csv_to_staging_json.rb \
  --csv <new.csv> \
  --output /tmp/<short_name>-staging.json \
  --account-code <account_code> \
  --short-name <short_name> \
  --title "<title>" \
  [--chart <chart.txt>] \
  [--rules <generated-payee-rules.yaml>] \
  [--rules <payee-rules-overrides.yaml>] \
  [--receipts-dir <receipts-dir>] \
  [--closing-day <day>] \
  [--debit-or-credit debit]
```

Check the printed summary and `out_of_period` array. Never silently drop or
force-include out-of-period rows; report them to the user.

### Step 3: Enrich Only `needs_review` Entries in Staging JSON

Read the chart of accounts, any prior-year journal, and the staging JSON.
Update **only** entries where `needs_review` is `true` (or `account_code` is
null/empty).

Strict rules for editing `/tmp/<short_name>-staging.json`:

- **Immutable fields:** Never edit `csv_row`, `date`, `amount`, or add/remove
  entries in `entries`.
- **Valid account codes only:** Every `account_code` must exist in the chart
  of accounts and differ from the journal's `@account_code`. Never blindly
  trust the bank's `csv_category` column.
- **Honest descriptions:** Write concise descriptions consistent with prior
  journals. Include the raw statement label when the clean name differs
  markedly. Never invent details (dining companions, item specs, conference
  names) not evidenced by the CSV, prior journal, or a matched receipt.
- **Parser-safe description lines:** Every line of `description` (split on
  `\n`) must be non-empty and must **not** start with a digit (`0-9`), `#`,
  `Receipt:`, or a directive (`@name:`, `doc_type:`, `account_code:`,
  `short_name:`, `debit_or_credit:`, `date_prefix`).
- **Receipts:** Only attach file paths that actually exist under
  `receipts/` (relative to `receipts/`). Never fabricate a path.
- **Uncertain entries:** If a merchant is still ambiguous after checking
  receipts, set the best tentative `account_code`, keep `"needs_review": true`,
  and explain what needs confirmation in `review_note` (this becomes a
  `# TODO:` comment in the rendered journal). Clear `"needs_review": false`
  once an entry is confidently resolved.

### Step 4: Verify Fidelity and Render the `.txt` Journal (Always Run)

**When to run:** After Step 3 is complete.

```bash
ruby scripts/examples/automation/render_journal.rb \
  --staging /tmp/<short_name>-staging.json \
  --csv <new.csv> \
  --output <output-journal.txt> \
  [--chart <chart.txt>] \
  [--receipts-dir <receipts-dir>] \
  [--strict]
```

- The script fails fast if row counts, `(date, amount)` pairs, or exact
  `BigDecimal` sums diverge from `<new.csv>`, or if any account code,
  description line, or receipt path is invalid.
- All dates are rendered as full `YYYY-MM-DD` (never `@date_prefix:`) via
  `RockBooks::Text::Writer.format_journal`.
- Pass `--strict` only when every `needs_review` item has been resolved;
  otherwise omit `--strict` so unresolved entries include `# TODO:` comments.

### Step 5: Validate the Full Book Set With RockBooks

**When to run:** Whenever `<output-journal.txt>` sits inside a complete
`rockbooks-inputs` directory with a chart of accounts.

```bash
rock_books -i <rockbooks-inputs-dir> check
```

Confirm exit status `0` with no errors or warnings.

## Final Report to the User

After Step 5 succeeds, return a concise summary with:

1. **Reconciliation:** total CSV rows, excluded payments (count + sum),
   out-of-period rows (if any), included entries (count + exact sum), and
   `rock_books check` result.
2. **Items still needing review:** every `# TODO:` entry (date, amount, raw
   merchant, tentative account code, and question).
3. **Rule updates suggested:** any newly seen recurring vendors worth adding
   to `<payee-rules.yaml>` for next year.
