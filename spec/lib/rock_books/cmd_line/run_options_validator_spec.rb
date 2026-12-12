# frozen_string_literal: true

require 'spec_helper'
require 'ostruct'
require_relative '../../../../lib/rock_books/cmd_line/run_options_validator'

RSpec.describe RockBooks::RunOptionsValidator do
  def validate(input_dir: __dir__, receipt_dir: __dir__, do_receipts: true)
    described_class.validate(
      OpenStruct.new(input_dir: input_dir, receipt_dir: receipt_dir, do_receipts: do_receipts)
    )
  end

  it 'accepts existing directories' do
    expect { validate }.not_to raise_error
  end

  it 'names every missing directory and explains the options, without stray indentation' do
    expect { validate(input_dir: '/no/input', receipt_dir: '/no/receipts') }
      .to raise_error(RockBooks::Error) { |error|
        expect(error.message).to start_with(
          "Input directory '/no/input' does not exist. \n" \
          "Receipts directory '/no/receipts' does not exist. \n\nRunning this program assumes"
        )
        expect(error.message).to match(/^\* an input directory/).and match(/^  with the -r/)
      }
  end

  it 'does not mention receipts if the command does not use them' do
    options = OpenStruct.new(input_dir: '/no/input', receipt_dir: '/no/receipts', do_receipts: true)
    expect { described_class.validate(options, uses_receipts: false) }
      .to raise_error(RockBooks::Error) { |error|
        expect(error.message).to include('/no/input', '--input_dir')
        expect(error.message).not_to match(/receipt/i)
      }
  end

  it 'ignores a missing receipts directory only when receipts are disabled' do
    expect { validate(receipt_dir: '/no/receipts') }
      .to raise_error(RockBooks::Error, /\AReceipts directory/)
    expect { validate(receipt_dir: '/no/receipts', do_receipts: false) }.not_to raise_error
  end
end
