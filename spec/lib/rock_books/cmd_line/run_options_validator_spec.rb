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

  it 'accepts existing directories and .json, .yaml, and .yml input files' do
    require 'tmpdir'

    expect { validate }.not_to raise_error

    Dir.mktmpdir do |dir|
      %w[books.json books.yaml books.yml books.JSON].each do |filename|
        path = File.join(dir, filename)
        File.write(path, '{}')
        expect { validate(input_dir: path) }.not_to raise_error
      end

      json_named_dir = File.join(dir, 'dir.json')
      Dir.mkdir(json_named_dir)
      expect { validate(input_dir: json_named_dir) }.not_to raise_error
    end
  end

  it 'rejects unsupported regular files passed as input path' do
    require 'tmpdir'

    Dir.mktmpdir do |dir|
      txt_file = File.join(dir, 'journal.txt')
      File.write(txt_file, '')
      expect { validate(input_dir: txt_file) }.to raise_error(
        RockBooks::Error,
        /Input file '.*journal\.txt' must be a \.json, \.yaml, or \.yml file/
      )
      expect { validate(input_dir: nil) }
        .to raise_error(RockBooks::Error, /Input path nil must be a non-empty String/)
      expect { validate(input_dir: "bad\0path") }
        .to raise_error(RockBooks::Error, /contains a null byte/)
    end
  end

  it 'names every missing path and explains the options, without stray indentation' do
    expect { validate(input_dir: '/no/input', receipt_dir: '/no/receipts') }
      .to raise_error(RockBooks::Error) { |error|
        expect(error.message).to start_with(
          "Input path '/no/input' does not exist.\n" \
          "Receipts directory '/no/receipts' does not exist.\n\nRunning this program assumes"
        )
        expect(error.message).to match(/^\* an input directory/).and match(/^  with the -r/)
        expect(error.message).to include('--input', '--receipts false')
      }
  end

  it 'does not mention receipts if the command does not use them' do
    options = OpenStruct.new(input_dir: '/no/input', receipt_dir: '/no/receipts', do_receipts: true)
    expect { described_class.validate(options, uses_receipts: false) }
      .to raise_error(RockBooks::Error) { |error|
        expect(error.message).to include('/no/input', '--input')
        expect(error.message).not_to match(/receipt/i)
      }
  end

  it 'ignores a missing receipts directory only when receipts are disabled' do
    expect { validate(receipt_dir: '/no/receipts') }
      .to raise_error(RockBooks::Error, /\AReceipts directory/)
    expect { validate(receipt_dir: '/no/receipts', do_receipts: false) }.not_to raise_error
  end
end
