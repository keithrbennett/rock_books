# CSV-to-Journal Automation Example Scripts

These standalone Ruby scripts demonstrate a deterministic **CSV -> staging
JSON -> RockBooks `.txt` journal** pipeline using a YAML payee-rules file and
RockBooks's own `Text::Writer` and `Text::JournalParser`.

All rendered journals use full ISO `YYYY-MM-DD` dates (no `@date_prefix:`).

For a ready-to-use prompt instructing an AI agent which script to run, when,
and how to review unresolved entries, see [AGENT_PROMPT.md](AGENT_PROMPT.md).

## Which Script to Run When

| Stage | Script | When to run | Input -> Output |
| --- | --- | --- | --- |
| 1. Bootstrap rules | `extract_payee_rules.rb` | Once per prior year (optional) | prior CSV + `.txt` -> `payee-rules.yaml` |
| 2. Stage CSV | `csv_to_staging_json.rb` | Always, for each new CSV | new CSV + YAML rules -> `staging.json` |
| 3. Review | *(human or agent)* | Whenever `needs_review_count > 0` | edit `needs_review` entries in `staging.json` |
| 4. Verify & render | `render_journal.rb` | Always, after review | `staging.json` + CSV -> RockBooks `.txt` |
| 5. Book-set check | `rock_books -i DIR check` | Always, after rendering | `rockbooks-inputs/` -> exit `0` |

## Workflow

1. **Bootstrap payee rules (once, from a prior year's CSV + `.txt` pair):**

   ```bash
   scripts/examples/automation/extract_payee_rules.rb \
     --csv path/to/2025-visa.csv \
     --journal path/to/2025-visa.txt \
     --output path/to/payee-rules.yaml
   ```

   Review the generated YAML: resolve any entries under `conflicts` (payees
   that mapped to more than one account in the prior year), move them into
   `exact` or `patterns`, and refine `always_review` for multi-purpose
   merchants (such as Amazon or Costco).

2. **Extract a new CSV into staging JSON:**

   ```bash
   scripts/examples/automation/csv_to_staging_json.rb \
     --csv path/to/2026-visa.csv \
     --output /tmp/2026-visa-staging.json \
     --account-code cc.visa \
     --short-name visa \
     --title "Visa Journal - 2026" \
     --chart path/to/chart-of-accounts.txt \
     --rules path/to/generated-payee-rules.yaml \
     --rules path/to/payee-rules-overrides.yaml \
     --receipts-dir path/to/receipts \
     --closing-day 21
   ```

   This deterministically parses amounts with `BigDecimal`, excludes `Payment`
   rows, inverts signs for `@debit_or_credit: debit`, quarantines
   out-of-period rows, sorts by statement cycle, applies your YAML payee
   rules, and matches unambiguous receipt files.

3. **Review only the `needs_review: true` entries in the staging JSON:**

   Fill in `account_code`, clean `description`, and `receipts` (either by hand
   or with an AI agent), without modifying `date`, `amount`, or adding/removing
   entries.

4. **Verify against the CSV and render the `.txt` journal:**

   ```bash
   scripts/examples/automation/render_journal.rb \
     --staging /tmp/2026-visa-staging.json \
     --csv path/to/2026-visa.csv \
     --output path/to/rockbooks-inputs/2026-visa.txt \
     --chart path/to/chart-of-accounts.txt \
     --receipts-dir path/to/receipts
   ```

   Pass `--strict` to fail if any entry is still marked `needs_review: true`.
   Otherwise, unresolved entries are emitted with `# TODO:` comments directly
   above them.

5. **Run RockBooks validation across the full book set:**

   ```bash
   rock_books -i path/to/rockbooks-inputs check
   ```

## YAML Payee Rules Format

See [sample-payee-rules.yaml](sample-payee-rules.yaml) for a minimal example.
Three top-level sections are supported:

- `exact`: mapping of cleaned merchant strings to either an `account_code`
  string (shorthand), `always_review` (to force manual review even if an
  earlier rules file assigned an account), or a mapping with `account_code`
  plus optional `description` and `receipt` template (for example,
  `multi/%{year}-hosting.pdf`). `extract_payee_rules.rb` intentionally omits
  descriptions so transaction-specific text is never carried into another year;
  when `description` is omitted, `csv_to_staging_json.rb` uses the cleaned CSV
  merchant text.
- `patterns`: ordered list of case-insensitive regex rules (`match`,
  `account_code`, optional `description`, optional `receipt`, or
  `always_review: true`) for vendors whose statement strings include invoice or
  order numbers.
- `always_review`: list of case-insensitive regexes for opaque or
  multi-purpose merchants that should never be auto-categorized.

### Layering an Overrides File

Pass `--rules` more than once to keep a generated rules file untouched while
maintaining a small hand-edited overrides file on top:

```bash
scripts/examples/automation/csv_to_staging_json.rb \
  --rules 2025-generated-rules.yaml \
  --rules payee-rules-overrides.yaml \
  ...
```

Later files win:

- In `exact`, set `PAYEE: always_review` (or `{ always_review: true,
  review_note: ... }`) to force manual choice for a vendor that the generated
  file mapped, set `{ review_description: true, review_note: ... }` to keep
  the matched `account_code` while flagging the entry to customize its
  description, set `PAYEE: new.acct` to change its account, or provide
  `{ description: ... }` alone to add a fixed description while keeping the
  base file's `account_code` and `receipt`.
- In `patterns`, later files are checked first (and matching `match` regexes
  replace earlier ones); `review_description: true` and `review_note:` work
  here too.
- `always_review` regex lists are combined across all files and take precedence
  over `exact` and `patterns`.
