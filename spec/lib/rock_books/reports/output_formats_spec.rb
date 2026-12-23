# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/reports/output_formats'

RSpec.describe RockBooks::OutputFormats do
  describe '.apply_cli_value and .finalize_cli_selection' do
    it 'accepts each format alone, combinations, case differences, and surrounding spaces' do
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'html')))
        .to eq(%i[html])
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'PDF')))
        .to eq(%i[pdf])
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'txt')))
        .to eq(%i[txt])
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'json')))
        .to eq(%i[json])
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'YAML')))
        .to eq(%i[yaml])
      expect(described_class.finalize_cli_selection(described_class.apply_cli_value(nil, 'html, pdf')))
        .to eq(%i[html pdf])
      expect(described_class.finalize_cli_selection(
        described_class.apply_cli_value(nil, 'yaml,txt,json,pdf,html')
      )).to eq(%i[html pdf txt json yaml])
    end

    it 'adds formats across repeated calls and ignores duplicates' do
      selected = described_class.apply_cli_value(nil, 'txt')
      selected = described_class.apply_cli_value(selected, 'html,txt')
      expect(described_class.finalize_cli_selection(selected)).to eq(%i[html txt])
    end

    it 'clears the selection where clear appears, ignoring case' do
      selected = described_class.apply_cli_value(nil, 'html,pdf')
      selected = described_class.apply_cli_value(selected, 'CLEAR,txt')
      expect(described_class.finalize_cli_selection(selected)).to eq(%i[txt])

      selected = described_class.apply_cli_value(nil, 'html,clear,pdf,clear,html')
      expect(described_class.finalize_cli_selection(selected)).to eq(%i[html])
    end

    it 'returns nil from finalize_cli_selection when never specified' do
      expect(described_class.finalize_cli_selection(nil)).to be_nil
    end

    it 'raises FormatError when selection is cleared and nothing follows' do
      selected = described_class.apply_cli_value(nil, 'clear')
      expect { described_class.finalize_cli_selection(selected) }.to raise_error(
        RockBooks::FormatError,
        "No output formats selected (selection was cleared with 'clear' and no formats followed). " \
          'Valid formats: html, pdf, txt, json, yaml.'
      )

      selected = described_class.apply_cli_value(nil, 'html,clear')
      expect { described_class.finalize_cli_selection(selected) }.to raise_error(RockBooks::FormatError)
    end

    it 'validates elements passed directly to finalize_cli_selection' do
      expect(described_class.finalize_cli_selection(['html'])).to eq(%i[html])
      expect { described_class.finalize_cli_selection(%i[bogus]) }.to raise_error(RockBooks::FormatError)
      expect { described_class.finalize_cli_selection(%i[html bogus]) }.to raise_error(RockBooks::FormatError)
      expect { described_class.finalize_cli_selection(123) }.to raise_error(RockBooks::FormatError)
    end

    it 'rejects blank, malformed, and unknown format values' do
      expect { described_class.apply_cli_value(nil, '') }.to raise_error(
        RockBooks::FormatError, 'No output format specified. Valid formats: html, pdf, txt, json, yaml.'
      )
      expect { described_class.apply_cli_value(nil, '   ') }.to raise_error(
        RockBooks::FormatError, 'No output format specified. Valid formats: html, pdf, txt, json, yaml.'
      )
      expect { described_class.apply_cli_value(nil, 'html,,pdf') }.to raise_error(
        RockBooks::FormatError,
        "Empty format name in 'html,,pdf'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, 'html,') }.to raise_error(
        RockBooks::FormatError, "Empty format name in 'html,'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, ',html') }.to raise_error(
        RockBooks::FormatError, "Empty format name in ',html'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, '=html') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format '=html'. Valid formats: html, pdf, txt, json, yaml. " \
          "Use '-f html' or '--format=html', not '-f=html'."
      )
      expect { described_class.apply_cli_value(nil, '=clear') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format '=clear'. Valid formats: html, pdf, txt, json, yaml. " \
          "Use '-f clear' or '--format=clear', not '-f=clear'."
      )
      expect { described_class.apply_cli_value(nil, '=') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format '='. Valid formats: html, pdf, txt, json, yaml. " \
          "Use '-f html' or '--format=html', not '-f='."
      )
      expect { described_class.apply_cli_value(nil, '=bogus') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format '=bogus'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, 'bogus,clear,html') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format 'bogus'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, 'yml') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format 'yml'. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.apply_cli_value(nil, 'html pdf') }.to raise_error(
        RockBooks::FormatError,
        "Unknown output format 'html pdf'. Valid formats: html, pdf, txt, json, yaml. " \
          'Separate multiple formats with commas.'
      )

      invalid_utf8 = (+"\xFFhtml").force_encoding(Encoding::UTF_8)
      expect { described_class.apply_cli_value(nil, invalid_utf8) }.to raise_error(
        RockBooks::FormatError, /Unknown output format.*Valid formats: html, pdf, txt, json, yaml\./
      )
      expect(described_class.apply_cli_value(nil, :pdf)).to eq(%i[pdf])
      [nil, 123].each do |bad|
        expect { described_class.apply_cli_value(nil, bad) }.to raise_error(RockBooks::FormatError)
      end
    end
  end

  describe '.parse_replacement, .resolve, and .fetch' do
    it 'accepts strings, symbols, format objects, comma lists, and flat arrays in canonical order' do
      expect(described_class.parse_replacement(:pdf)).to eq(%i[pdf])
      expect(described_class.parse_replacement('HTML')).to eq(%i[html])
      expect(described_class.parse_replacement('txt, html')).to eq(%i[html txt])
      expect(described_class.parse_replacement(%w[txt pdf])).to eq(%i[pdf txt])
      expect(described_class.parse_replacement(['html,pdf', :txt, :pdf])).to eq(%i[html pdf txt])

      resolved = described_class.resolve(%i[txt html])
      expect(resolved.map(&:name)).to eq(%i[html txt])
      expect(described_class.resolve(resolved).map(&:name)).to eq(%i[html txt])
      expect(described_class.resolve(described_class.fetch('PDF')).map(&:name)).to eq(%i[pdf])
      expect(described_class.fetch(described_class.fetch(:pdf))).to equal(described_class.fetch(:pdf))
      expect(described_class.fetch(RockBooks::Formats::PdfFormat.new)).to equal(described_class.fetch(:pdf))
      expect(described_class.resolve(RockBooks::Formats::PdfFormat.new))
        .to eq([described_class.fetch(:pdf)])
    end

    it 'raises FormatError for invalid inputs to fetch and unregistered BaseFormat instances' do
      [:bogus, :clear, '', '   ', nil, 123, RockBooks::Formats::BaseFormat.new].each do |bad|
        expect { described_class.fetch(bad) }.to raise_error(RockBooks::FormatError)
      end

      custom_format = Class.new(RockBooks::Formats::BaseFormat) { def name = :pdf }.new
      [RockBooks::Formats::BaseFormat.new, custom_format, [custom_format]].each do |bad|
        expect { described_class.resolve(bad) }.to raise_error(RockBooks::FormatError)
      end
    end

    it 'rejects empty values, nil, clear, nested arrays, and non-string/symbol types' do
      expect { described_class.parse_replacement([]) }.to raise_error(
        RockBooks::FormatError, 'No output formats selected. Valid formats: html, pdf, txt, json, yaml.'
      )
      expect { described_class.parse_replacement('') }.to raise_error(
        RockBooks::FormatError, 'No output format specified. Valid formats: html, pdf, txt, json, yaml.'
      )
      expect { described_class.parse_replacement('   ') }.to raise_error(
        RockBooks::FormatError, 'No output format specified. Valid formats: html, pdf, txt, json, yaml.'
      )
      expect { described_class.parse_replacement(:clear) }.to raise_error(
        RockBooks::FormatError,
        "Format 'clear' is only valid with -f/--format. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.parse_replacement('clear,pdf') }.to raise_error(
        RockBooks::FormatError,
        "Format 'clear' is only valid with -f/--format. Valid formats: html, pdf, txt, json, yaml."
      )
      expect { described_class.parse_replacement(nil) }.to raise_error(
        RockBooks::FormatError, /Invalid output format nil \(NilClass\)/
      )
      expect { described_class.parse_replacement(123) }.to raise_error(
        RockBooks::FormatError, /Invalid output format 123 \(Integer\)/
      )
      expect { described_class.parse_replacement([:pdf, nil]) }.to raise_error(
        RockBooks::FormatError, /Invalid output format nil \(NilClass\)/
      )
      expect { described_class.parse_replacement([[:pdf]]) }.to raise_error(
        RockBooks::FormatError, /Invalid output format \[:pdf\] \(Array\)/
      )
    end
  end

  describe '.default_hint' do
    it 'returns nil when no unselected formats exist' do
      stub_const('RockBooks::OutputFormats::DEFAULT_NAMES', %i[html pdf txt json yaml].freeze)
      expect(described_class.default_hint(mode: :cli)).to be_nil
      expect(described_class.default_hint(mode: :shell)).to be_nil
    end

    it 'returns the exact CLI and shell hints when html is the default' do
      expect(described_class.default_hint(mode: :cli)).to eq(
        'Only html was written. Also available: pdf, txt, json, yaml. ' \
        'To choose formats, use -f/--format, for example: rock_books -f html,pdf w'
      )
      expect(described_class.default_hint(mode: :shell)).to eq(
        'Only html was written. Also available: pdf, txt, json, yaml. ' \
        "To write another format, pass it to w, for example: w :pdf or w 'pdf'"
      )
    end

    it 'raises ArgumentError for an unknown mode when other formats exist' do
      expect { described_class.default_hint(mode: :other) }.to raise_error(ArgumentError, /Unknown hint mode/)
    end
  end
end
