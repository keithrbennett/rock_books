# frozen_string_literal: true

require 'spec_helper'
require 'ostruct'
require_relative '../../../../lib/rock_books/helpers/book_set_loader'
require_relative '../../../../lib/rock_books/reports/index_html_page'
require_relative '../../../../lib/rock_books/reports/output_formats'
require_relative '../../../../lib/rock_books/reports/report_context'

RSpec.describe RockBooks::IndexHtmlPage do
  let(:sample_input_dir) do
    File.expand_path('../../../../sample_data/minimal/rockbooks-inputs', __dir__)
  end
  let(:run_options) do
    OpenStruct.new(input_dir: sample_input_dir, extra_output_line: true, do_receipts: false)
  end
  let(:book_set) { RockBooks::BookSetLoader.load(run_options) }
  let(:context) { RockBooks::ReportContext.new(book_set, report_time: Time.utc(2019, 1, 1), version: 'x.y.z') }

  def render_with(formats)
    described_class.new(
      context: context, metadata: 'meta', run_options: run_options, formats: formats
    ).generate
  end

  it 'omits the other-formats section when only html is selected (or formats is omitted)' do
    html = render_with(RockBooks::OutputFormats.resolve(%i[html]))
    expect(html).not_to include('id="other-formats"')
    expect(html).not_to include('../pdf')
    expect(html).not_to include('../txt')

    default_html = described_class.new(context: context, metadata: 'meta', run_options: run_options).generate
    expect(default_html).not_to include('id="other-formats"')

    nil_html = render_with(nil)
    expect(nil_html).not_to include('id="other-formats"')
  end

  it 'renders a singular heading and single link when one other format is selected' do
    pdf_html = render_with(RockBooks::OutputFormats.resolve(%i[html pdf]))
    expect(pdf_html).to include('Reports in PDF Format')
    expect(pdf_html).to include('href="../pdf"')
    expect(pdf_html).not_to include('href="../txt"')

    txt_html = render_with(RockBooks::OutputFormats.resolve(%i[html txt]))
    expect(txt_html).to include('Reports in Text Format')
    expect(txt_html).to include('href="../txt"')
    expect(txt_html).not_to include('href="../pdf"')
  end

  it 'renders plural heading and both links when PDF and Text are selected' do
    html = render_with(RockBooks::OutputFormats.resolve(%i[html pdf txt]))
    expect(html).to include('Reports in PDF and Text Formats')
    expect(html).to include('href="../pdf"')
    expect(html).to include('href="../txt"')
  end

  it 'links directly to json/reports.json and yaml/reports.yaml when JSON and YAML are selected' do
    json_html = render_with(%i[html json])
    expect(json_html).to include('Reports in JSON Format')
    expect(json_html).to include('href="../json/reports.json"')
    expect(json_html).not_to include('href="../yaml/reports.yaml"')

    all_html = render_with(%i[html pdf txt json yaml])
    expect(all_html).to include('Reports in PDF, Text, JSON, and YAML Formats')
    expect(all_html).to include('href="../pdf"', 'href="../txt"', 'href="../json/reports.json"',
      'href="../yaml/reports.yaml"')
  end

  it 'accepts format names and strings directly and canonicalizes format object arrays' do
    html = render_with(%i[txt pdf txt])
    expect(html).to include('Reports in PDF and Text Formats')
    expect(html.index('href="../pdf"')).to be < html.index('href="../txt"')

    txt_fmt = RockBooks::OutputFormats.fetch(:txt)
    pdf_fmt = RockBooks::OutputFormats.fetch(:pdf)
    obj_html = render_with([txt_fmt, pdf_fmt, txt_fmt])
    expect(obj_html).to include('Reports in PDF and Text Formats')
    expect(obj_html.index('href="../pdf"')).to be < obj_html.index('href="../txt"')
    expect(obj_html.scan('href="../txt"').size).to eq(1)

    csv_html = render_with('html,txt')
    expect(csv_html).to include('Reports in Text Format')
    expect(csv_html).to include('href="../txt"')

    expect { render_with(:bogus) }.to raise_error(RockBooks::FormatError)
    expect { render_with([RockBooks::Formats::BaseFormat.new]) }.to raise_error(RockBooks::FormatError)
  end

  it 'formats three or more other formats with an Oxford comma' do
    page = described_class.new(context: context, metadata: 'meta', run_options: run_options)
    expect(page.send(:build_other_formats_heading, %w[PDF Text CSV]))
      .to eq('Reports in PDF, Text, and CSV Formats')
  end
end
