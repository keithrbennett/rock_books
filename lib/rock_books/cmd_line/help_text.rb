# frozen_string_literal: true

require_relative '../constants'
require_relative '../reports/output_formats'
require_relative '../version'

module RockBooks
  FORMAT_HELP_LINE = '-f, --format FORMATS          output formats ' \
    "(#{OutputFormats.names.join(', ')}, or #{OutputFormats::CLEAR_KEYWORD}), " \
    "repeatable, default: #{OutputFormats::DEFAULT_NAMES.join(', ')}".freeze

  # Printed by the 'h' command, and when a command is missing or unrecognized.
  HELP_TEXT = "
Command Line Switches:        [rock-books version #{RockBooks::VERSION} at https://github.com/keithrbennett/rock_books]

-e, --[no-]extra_output_line  separate transactions with a blank line, default: #{RockBooks::DEFAULT_EXTRA_LINE_ENABLED}
#{FORMAT_HELP_LINE}
-h, --help                    show this help
-i, --input PATH              input directory (.txt) or .json/.yaml/.yml file, default: '#{DEFAULT_INPUT_DIR}'
-o, --output_dir DIR          output (reports) directory specification, default: '#{DEFAULT_OUTPUT_DIR}'
-r, --receipt_dir DIR         receipts directory, default: '#{DEFAULT_RECEIPT_DIR}'
-s, --shell                   run in shell mode
-v, --[no-]verbose            verbose mode
    --content KIND            export_data content kind (documents or data), default: documents
    --[no-]default_spacing    add blank lines in export_data txt output when no comments/spacing
    --[no-]receipts           include or disable receipt reporting and validation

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

".freeze
end
