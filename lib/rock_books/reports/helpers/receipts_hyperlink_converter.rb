# frozen_string_literal: true

require 'cgi/escape'
require_relative '../../constants'

module RockBooks
  class ReceiptsHyperlinkConverter
    def self.convert(html_string, html_filespec, single_account: nil)
      ReceiptsHyperlinkConverter.new(html_string, html_filespec, single_account: single_account).convert
    end

    BANNER_LINE_REGEX = /\A-{40,}\z/
    RECEIPT_REGEX = /\A(\s*)Receipt:\s*(\S.*)/
    INVOICE_REGEX = /\A(\s*)Invoice:\s*(\S.*)/

    attr_reader :html_string, :num_dirs_up

    def initialize(html_string, html_filespec, single_account: nil)
      @html_string = html_string
      is_single_account = single_account.nil? ? html_filespec.include?('/single-account/') : single_account
      @num_dirs_up = is_single_account ? 3 : 2
    end

    def convert
      lines = html_string.split("\n")
      banner_range = initial_banner_range(lines)

      lines.each_with_index.map do |line, idx|
        next line if banner_range&.cover?(idx)

        if (matches = RECEIPT_REGEX.match(line))
          anchor_line(matches[1], matches[2].strip, 'receipts')
        elsif (matches = INVOICE_REGEX.match(line))
          anchor_line(matches[1], matches[2].strip, 'invoices')
        else
          line
        end
      end.join("\n")
    end


    private def initial_banner_range(lines)
      pre_idx = lines.index { |l| /<pre\b/i.match?(l) }
      body_start = pre_idx ? pre_idx + 1 : 0
      open_idx = (body_start...lines.length).find { |i| !lines[i].strip.empty? }
      return nil unless open_idx && BANNER_LINE_REGEX.match?(lines[open_idx].strip)

      close_idx = ((open_idx + 1)...lines.length).find { |i| BANNER_LINE_REGEX.match?(lines[i].strip) }
      close_idx ? (open_idx..close_idx) : nil
    end


    # If the HTML file being created is in DATA_DIR/rockbooks-reports/html/single-account, then
    #   the processed link should be '../../../receipts/[receipt_filespec]'
    # else it's in DATA_DIR/rockbooks-reports/html, and
    #   the processed link should be '../../receipts/[receipt_filespec]'
    #
    # `dir_name` will be 'receipts' or 'invoices'
    private def dirized_filespec(listed_filespec, dir_name)
      segments = listed_filespec.split(%r{[/\\]}).reject { |seg| seg.empty? || seg == '.' }
      encoded_segments = segments.map { |seg| CGI.escapeURIComponent(seg) }
      File.join('../' * num_dirs_up, dir_name, *encoded_segments)
    end

    private def anchor_line(leading_whitespace, listed_filespec, dir_name)
      label = {
        'receipts' => 'Receipt',
        'invoices' => 'Invoice',
      }.fetch(dir_name)

      raw_filespec = CGI.unescapeHTML(listed_filespec)
      escaped_text = CGI.escapeHTML(raw_filespec)

      unless RockBooks.safe_relative_path?(raw_filespec)
        return "#{leading_whitespace}#{label}: #{escaped_text}"
      end

      escaped_href = CGI.escapeHTML(dirized_filespec(raw_filespec, dir_name))
      %(#{leading_whitespace}#{label}: <a href="#{escaped_href}">#{escaped_text}</a>)
    end
  end
end
