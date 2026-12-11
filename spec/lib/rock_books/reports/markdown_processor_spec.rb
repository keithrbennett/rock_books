# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require 'zlib'
require_relative '../../../../lib/rock_books/reports/markdown_processor'

RSpec.describe RockBooks::MarkdownProcessor do
  # Extracts rendered text strings from Prawn PDF content streams (raw or FlateDecode).
  def extract_pdf_text(pdf_path)
    raw = File.binread(pdf_path).force_encoding('ASCII-8BIT')
    streams = raw.scan(/stream\r?\n(.*?)endstream/m).flatten
    chunks = []
    streams.each do |stream|
      decoded = begin
        Zlib::Inflate.inflate(stream.strip)
      rescue Zlib::Error
        stream
      end
      pattern = /\[(.*?)\]\s*TJ|\(((?:\\.|[^\\)])*)\)\s*Tj|<([0-9A-Fa-f]+)>\s*Tj/m
      decoded.scan(pattern) do |tj_array, tj_lit, tj_hex|
        if tj_array
          parts = tj_array.scan(/\(((?:\\.|[^\\)])*)\)|<([0-9A-Fa-f]+)>/).map do |lit, hex|
            lit ? unescape_pdf_string(lit) : decode_pdf_hex(hex)
          end
          chunks << parts.join
        elsif tj_lit
          chunks << unescape_pdf_string(tj_lit)
        elsif tj_hex
          chunks << decode_pdf_hex(tj_hex)
        end
      end
    end
    chunks.join("\n")
  end

  def decode_pdf_hex(hex)
    [hex].pack('H*')
      .force_encoding('Windows-1252')
      .encode('UTF-8', invalid: :replace, undef: :replace)
  end

  def unescape_pdf_string(str)
    str.gsub(/\\([()\\])/, '\1')
      .force_encoding('Windows-1252')
      .encode('UTF-8', invalid: :replace, undef: :replace)
  end

  let(:sample_markdown) do
    <<~MD
      # Quarterly Notes

      This paragraph has *italic*, **bold**, `inline_code`, a footnote[^1], and a [link](https://example.com).

      ## Checklist

      - [x] Done task
      - [ ] Pending task
      - First item
        - Nested item
      - Second item

      Empty label link: [](https://empty-label.example.com)

      3. Ordered three
      4. Ordered four

      Strikethrough: ~~old price~~ new price.

      <div></div>

      ### Code Sample

      ```ruby
      # A comment starting with hash should stay literal
      def hello(name)
        puts "Hello, \#{name}"
      end
      ```

      > A blockquote with **emphasis**.

      ---

      <!-- hidden xml comment -->

      Unicode test: — “smart quotes”, decomposed cafe\u0301, and 🚀 rocket.

      | Col A | Col B |
      | ----- | ----- |
      | 1     | 2     |

      [^1]: Footnote text.
    MD
  end

  describe '.markdown_to_html' do
    it 'renders semantic HTML including GFM fenced code blocks and tables' do
      html = described_class.markdown_to_html(sample_markdown)

      expect(html).to include('<h1')
      expect(html).to include('Quarterly Notes')
      expect(html).to include('<em>italic</em>')
      expect(html).to include('<strong>bold</strong>')
      expect(html).to include('<code>inline_code</code>')
      expect(html).to include('<a href="https://example.com">link</a>')
      expect(html).to include('<ul>')
      expect(html).to include('<ol>')
      expect(html).to include('<pre><code class="language-ruby">')
      expect(html).to include('def hello(name)')
      expect(html).to include('<blockquote>')
      expect(html).to include('<hr />')
      expect(html).to include('<table>')
    end
  end

  describe '.render_html' do
    it 'writes a styled standalone HTML document with escaped title and without a pre wrapper' do
      Dir.mktmpdir do |dir|
        html_path = File.join(dir, 'nested', 'notes.html')
        described_class.render_html(html_path, sample_markdown, title: 'P&L <draft>')

        expect(File.exist?(html_path)).to be true
        html = File.read(html_path)
        expect(html).to include('<title>P&amp;L &lt;draft&gt;</title>')
        expect(html).to include('<h1')
        expect(html).not_to include("<pre>\n<h1")
      end
    end
  end

  describe '.render_pdf' do
    it 'renders headings, code blocks, blockquotes, horizontal rules, tables, and normalized accents' do
      Dir.mktmpdir do |dir|
        pdf_path = File.join(dir, 'sample.pdf')
        described_class.render_pdf(pdf_path, sample_markdown, metadata: { Title: 'Quarterly Notes' })

        raw = File.binread(pdf_path)
        expect(raw.start_with?('%PDF-')).to be true

        extracted = extract_pdf_text(pdf_path)
        expect(extracted).to include('Quarterly Notes')
        expect(extracted).to include('# A comment starting with hash should stay literal')
        expect(extracted).to include('def hello(name)')
        expect(extracted).to include('A blockquote with')
        expect(extracted).to include('emphasis')
        expect(extracted).to include('3. Ordered three')
        expect(extracted).to include('4. Ordered four')
        expect(extracted).to include('old price')
        expect(extracted).not_to match(/^div$/)
        expect(extracted).to include('Col A')
        expect(extracted).to include('Col B')
        expect(extracted).to include('[1]')
        expect(extracted).to include('Footnote text.')
        expect(extracted).to include('[x]')
        expect(extracted).to include('Done task')
        expect(extracted).to include('[ ]')
        expect(extracted).to include('Pending task')
        expect(extracted).to include('https://empty-label.example.com')
        expect(extracted).not_to include('(https://empty-label.example.com)')
        expect(extracted).to include("caf\u00E9")
        expect(extracted).not_to include('hidden xml comment')
        expect(extracted).not_to include('#<Kramdown::Element')
        # Horizontal rule draws a stroked line segment in the content stream
        expect(raw).to match(/\d+(?:\.\d+)? \d+(?:\.\d+)? l\nS\n/)
      end
    end

    it 'paginates multi-page markdown documents cleanly' do
      long_markdown = (1..25).map do |i|
        "## Section #{i}\n\n" + ('Lorem ipsum dolor sit amet, consectetur adipiscing elit. ' * 10)
      end.join("\n\n")

      Dir.mktmpdir do |dir|
        pdf_path = File.join(dir, 'long.pdf')
        described_class.render_pdf(pdf_path, long_markdown, metadata: { Title: 'Long Doc' })

        bytes = File.binread(pdf_path)
        expect(bytes.start_with?('%PDF-')).to be true
        expect(bytes.scan(%r{/Type\s*/Page\b}).size).to be >= 2
      end
    end

    it 'flows soft-wrapped consecutive lines as a single paragraph in HTML and PDF' do
      wrapped = "First line of paragraph.\nSecond line with `wrapped\ncode`.\nThird line."

      html = described_class.markdown_to_html(wrapped)
      expect(html).not_to include('<br')

      Dir.mktmpdir do |dir|
        pdf_path = File.join(dir, 'wrapped.pdf')
        described_class.render_pdf(pdf_path, wrapped, metadata: { Title: "caf\xE9".b })

        extracted = extract_pdf_text(pdf_path)
        expect(extracted).to include('First line of paragraph. Second line with')
        expect(extracted).to include('wrapped code')
      end
    end

    it 'renders image placeholders and explicit line breaks and cleans up temp files on error' do
      md = "Line one  \nLine two with ![Receipt Photo](img.png)"

      Dir.mktmpdir do |dir|
        pdf_path = File.join(dir, 'img_br.pdf')
        described_class.render_pdf(pdf_path, md)

        extracted = extract_pdf_text(pdf_path)
        expect(extracted).to include('[Image: Receipt Photo]')
        expect(extracted).to include('Line one')
        expect(extracted).to include('Line two')

        # Target is a directory -> rename fails, temp file must be cleaned up
        dir_target = File.join(dir, 'as_dir.pdf')
        FileUtils.mkdir_p(dir_target)
        expect { described_class.render_pdf(dir_target, '# Test') }.to raise_error(SystemCallError)
        expect(Dir.glob(File.join(dir, '*.tmp.*'))).to be_empty
      end
    end

    it 'takes metadata as a keyword, rejecting a positional hash' do
      Dir.mktmpdir do |dir|
        pdf_path = File.join(dir, 'positional.pdf')
        expect { described_class.render_pdf(pdf_path, '# T', { Title: 'T' }) }.to raise_error(ArgumentError)
        expect(File.exist?(pdf_path)).to be false
      end
    end
  end
end
