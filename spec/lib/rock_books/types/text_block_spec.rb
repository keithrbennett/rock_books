# frozen_string_literal: true

require_relative '../../../../lib/rock_books/types/text_block'

module RockBooks
  RSpec.describe RockBooks::TextBlock do
    it 'preserves blank lines and comments with every line ending in a newline' do
      block = described_class.new(text: "\n# moved from savings\n\n")
      expect(block).to be_frozen
      expect(block.text).to eq("\n# moved from savings\n\n")
      expect(block.text).to be_frozen
      expect(block.lines).to eq(['', '# moved from savings', ''])
      expect(block.lines).to be_frozen
      expect(block.to_h).to eq('text' => "\n# moved from savings\n\n")
    end

    it 'normalizes whitespace-only blank lines to empty lines (one blank line is "\\n")' do
      expect(described_class.new(text: '   ').text).to eq("\n")
      expect(described_class.new(text: "\t  \n").text).to eq("\n")
      expect(described_class.new(text: "  \n  # indented comment\n\t\n").text)
        .to eq("\n  # indented comment\n\n")
    end

    it 'normalizes CRLF line endings and appends a missing trailing newline' do
      expect(described_class.new(text: '# Assets').text).to eq("# Assets\n")
      expect(described_class.new(text: "\r\n# Assets\r\n\r\n").text).to eq("\n# Assets\n\n")
    end

    it 'builds from an array of chomped lines via from_lines' do
      block = described_class.from_lines(['', '', '# Assets', ''])
      expect(block).to eq(described_class.new(text: "\n\n# Assets\n\n"))

      expect { described_class.from_lines([]) }.to raise_error(Error, /non-empty Array/)
      expect { described_class.from_lines(['# ok', 123]) }.to raise_error(Error, /non-empty Array/)
    end

    it 'rejects empty text, non-strings, bare carriage returns, and non-comment content' do
      expect { described_class.new(text: '') }.to raise_error(Error, /cannot be empty/)
      expect { described_class.new(text: nil) }.to raise_error(Error, /must be a String/)
      expect { described_class.new(text: "# a\r# b\n") }.to raise_error(Error, /bare carriage returns/)
      expect { described_class.new(text: "# ok\nnot a comment\n") }
        .to raise_error(Error, /Invalid line in text block.*"not a comment"/)
    end
  end
end
