# frozen_string_literal: true

require 'erb'
require 'fileutils'
require 'kramdown'
require 'kramdown-parser-gfm'
require 'prawn'

require_relative 'helpers/erb_helper'

module RockBooks
  class MarkdownProcessor
    HEADING_SIZES = { 1 => 20, 2 => 16, 3 => 13, 4 => 11.5, 5 => 10.5, 6 => 10 }.freeze
    ORPHAN_HEADING_THRESHOLD = 72
    BODY_FONT = 'Helvetica'
    MONO_FONT = 'Courier'
    BODY_SIZE = 10.5
    CODE_SIZE = 9

    SMART_QUOTES = {
      lsquo: "\u2018",
      rsquo: "\u2019",
      ldquo: "\u201C",
      rdquo: "\u201D",
    }.freeze

    TYPOGRAPHIC_SYMS = {
      mdash:       "\u2014",
      ndash:       "\u2013",
      hellip:      "\u2026",
      laquo:       "\u00AB",
      raquo:       "\u00BB",
      laquo_space: "\u00AB ",
      raquo_space: " \u00BB",
    }.freeze

    KRAMDOWN_OPTIONS = { input: 'GFM', hard_wrap: false }.freeze

    def self.markdown_to_html(markdown_content)
      Kramdown::Document.new(markdown_content.to_s, **KRAMDOWN_OPTIONS).to_html
    end

    def self.render_pdf(pdf_filespec, markdown_content, metadata = {})
      Prawn::Fonts::AFM.hide_m17n_warning = true
      doc = Kramdown::Document.new(markdown_content.to_s, **KRAMDOWN_OPTIONS)
      safe_metadata = sanitize_metadata(metadata)
      dir = File.dirname(pdf_filespec)
      FileUtils.mkdir_p(dir)

      atomic_write(pdf_filespec) do |tmp_path|
        Prawn::Document.generate(tmp_path, info: safe_metadata, margin: [54, 54, 60, 54]) do |pdf|
          pdf.font(BODY_FONT, size: BODY_SIZE)
          pdf.fill_color('111111')
          PdfRenderer.new(pdf).render(doc.root)
          pdf.number_pages(
            'Page <page> of <total>',
            at:    [pdf.bounds.right - 120, -24],
            width: 120,
            align: :right,
            size:  9,
            color: '666666'
          )
        end
      end
    end

    def self.render_html(html_filespec, markdown_content, title: nil)
      html_body = markdown_to_html(markdown_content)
      page_title = title || File.basename(html_filespec, '.html')
      html_content = ErbHelper.render_hashes(
        'html/markdown_page.html.erb',
        { report_body: html_body, title: page_title },
        {}
      )
      FileUtils.mkdir_p(File.dirname(html_filespec))
      atomic_write(html_filespec) { |tmp_path| File.write(tmp_path, html_content) }
      html_filespec
    end

    def self.sanitize_metadata(metadata)
      return {} unless metadata.is_a?(Hash)

      metadata.transform_values do |value|
        next value unless value.is_a?(String)

        value.encode('UTF-8', invalid: :replace, undef: :replace)
      end
    end
    private_class_method :sanitize_metadata

    def self.atomic_write(target_path)
      tmp_path = "#{target_path}.tmp.#{Process.pid}.#{Thread.current.object_id}"
      yield(tmp_path)
      File.rename(tmp_path, target_path)
    rescue
      File.delete(tmp_path) if tmp_path && File.exist?(tmp_path)
      raise
    end
    private_class_method :atomic_write

    # Walks a Kramdown AST and writes formatted content into a Prawn::Document.
    class PdfRenderer
      def initialize(pdf)
        @pdf = pdf
        @footnotes = []
      end

      def render(element)
        case element.type
        when :root
          element.children.each { |child| render(child) }
          render_footnotes if @footnotes.any?
        when :blank, :comment, :xml_comment, :eob
          # Ignored or handled by block spacing.
        when :header
          render_header(element)
        when :p
          render_paragraph(element)
        when :ul
          render_list(element, ordered: false)
        when :ol
          render_list(element, ordered: true)
        when :codeblock
          render_codeblock(element)
        when :blockquote
          render_blockquote(element)
        when :hr
          render_hr
        when :table
          render_table(element)
        else
          render_fallback(element)
        end
      end

      private def with_fill_color(color)
        previous = @pdf.fill_color
        @pdf.fill_color(color)
        yield
      ensure
        @pdf.fill_color(previous)
      end

      private def with_stroke_color(color)
        previous = @pdf.stroke_color
        @pdf.stroke_color(color)
        yield
      ensure
        @pdf.stroke_color(previous)
      end

      private def render_header(element)
        level = element.options[:level] || 1
        size = HEADING_SIZES[level] || BODY_SIZE

        @pdf.start_new_page if @pdf.cursor < ORPHAN_HEADING_THRESHOLD
        @pdf.move_down(level == 1 ? 6 : 10)
        @pdf.font(BODY_FONT, size: size, style: :bold) do
          @pdf.text(render_inline(element), inline_format: true, leading: 3)
        end
        @pdf.move_down(5)
      end

      private def render_paragraph(element)
        content = render_inline(element)
        return if content.strip.empty?

        @pdf.text(content, inline_format: true, leading: 3)
        @pdf.move_down(8)
      end

      private def render_list(element, ordered:)
        number = element.options[:first_list_marker].to_i
        number = 1 if number < 1
        element.children.each do |item|
          next unless item.type == :li

          marker = ordered ? "#{number}. " : "\u2022 "
          number += 1 if ordered
          render_list_item(item, marker)
        end
        @pdf.move_down(4)
      end

      private def render_list_item(item, marker)
        children = item.children.reject { |c| c.type == :blank }
        return if children.empty?

        @pdf.indent(16) do
          first = children.first
          if first.type == :p
            @pdf.text("#{marker}#{render_inline(first)}", inline_format: true, leading: 2)
            @pdf.move_down(3)
            children[1..].each { |child| render(child) }
          else
            @pdf.text(marker, leading: 2)
            children.each { |child| render(child) }
          end
        end
      end

      private def render_codeblock(element)
        code = sanitize_for_pdf(element.value.to_s.chomp).gsub("\t", '    ')
        # Preserve leading indentation per line without turning interior spaces into NBSPs.
        preserved = code.gsub(/^ +/) { |spaces| "\u00A0" * spaces.length }

        @pdf.move_down(4)
        @pdf.indent(12) do
          @pdf.font(MONO_FONT, size: CODE_SIZE) do
            with_fill_color('222222') do
              @pdf.text(preserved, leading: 2)
            end
          end
        end
        @pdf.move_down(8)
      end

      private def render_blockquote(element)
        @pdf.move_down(4)
        @pdf.indent(18) do
          @pdf.font(BODY_FONT, size: BODY_SIZE, style: :italic) do
            with_fill_color('444444') do
              element.children.each { |child| render(child) }
            end
          end
        end
        @pdf.move_down(4)
      end

      private def render_hr
        @pdf.start_new_page if @pdf.cursor < 24
        @pdf.move_down(6)
        with_stroke_color('999999') do
          @pdf.stroke_horizontal_rule
        end
        @pdf.move_down(10)
      end

      private def render_table(element)
        @pdf.move_down(4)
        element.children.each do |section|
          is_header = (section.type == :thead)
          section.children.each do |row|
            next unless row.type == :tr

            cells = row.children.map { |cell| render_inline(cell).strip }
            line = cells.join('  |  ')
            if is_header
              @pdf.font(BODY_FONT, size: BODY_SIZE, style: :bold) do
                @pdf.text(line, inline_format: true, leading: 2)
              end
            else
              @pdf.text(line, inline_format: true, leading: 2)
            end
            @pdf.move_down(3)
          end
        end
        @pdf.move_down(5)
      end

      private def render_footnotes
        render_hr
        @pdf.font(BODY_FONT, size: 9) do
          @footnotes.each do |name, def_el|
            next unless def_el

            children = def_el.children.reject { |c| c.type == :blank }
            next if children.empty?

            prefix = "[#{escape_inline(name)}] "
            first = children.first
            if first.type == :p
              @pdf.text("#{prefix}#{render_inline(first)}", inline_format: true, leading: 2)
              @pdf.move_down(4)
              @pdf.indent(14) { children[1..].each { |child| render(child) } }
            else
              @pdf.text(prefix, inline_format: true, leading: 2)
              @pdf.indent(14) { children.each { |child| render(child) } }
            end
          end
        end
      end

      private def render_fallback(element)
        text = extract_plain_text(element).strip
        return if text.empty?

        @pdf.text(sanitize_for_pdf(text), leading: 3)
        @pdf.move_down(8)
      end

      private def render_inline(element)
        element.children.map { |child| inline_node_to_prawn(child) }.join
      end

      private def inline_node_to_prawn(node)
        case node.type
        when :text
          escape_inline(node.value.to_s.gsub(/\r?\n/, ' '))
        when :strong
          "<b>#{render_inline(node)}</b>"
        when :em
          "<i>#{render_inline(node)}</i>"
        when :codespan
          "<font name='#{MONO_FONT}'>#{escape_inline(node.value.to_s.gsub(/\r?\n/, ' '))}</font>"
        when :a
          href = node.attr['href'].to_s
          label = render_inline(node)
          if href.empty? || label.empty? || label == escape_inline(href)
            "<color rgb='0055AA'><u>#{label.empty? ? escape_inline(href) : label}</u></color>"
          else
            "<color rgb='0055AA'><u>#{label}</u></color> (#{escape_inline(href)})"
          end
        when :br
          "\n"
        when :smart_quote
          SMART_QUOTES[node.value] || '"'
        when :typographic_sym
          TYPOGRAPHIC_SYMS[node.value] || escape_inline(node.value.to_s)
        when :entity
          escape_inline(node.value.respond_to?(:char) ? node.value.char : node.value.to_s)
        when :img
          alt = node.attr['alt'].to_s
          src = node.attr['src'].to_s
          escape_inline("[Image: #{alt.empty? ? src : alt}]")
        when :footnote
          name = node.options[:name].to_s
          @footnotes << [name, node.value] unless @footnotes.any? { |n, _| n == name }
          escape_inline("[#{name}]")
        when :html_element
          tag = node.value.to_s.downcase
          if tag == 'br'
            "\n"
          elsif tag == 'input' && node.attr['type'].to_s.downcase == 'checkbox'
            node.attr.key?('checked') ? '[x] ' : '[ ] '
          elsif tag == 'del'
            "<strikethrough>#{render_inline(node)}</strikethrough>"
          else
            node.children.any? ? render_inline(node) : ''
          end
        when :xml_comment, :comment
          ''
        else
          if node.children.any?
            render_inline(node)
          elsif node.value.is_a?(String)
            escape_inline(node.value)
          else
            ''
          end
        end
      end

      private def extract_plain_text(node)
        return '' if %i[xml_comment comment eob].include?(node.type)

        if node.children.empty?
          return '' if node.type == :html_element
          return node.value if node.value.is_a?(String)

          return ''
        end

        node.children.map { |c| extract_plain_text(c) }.reject(&:empty?).join(' ')
      end

      private def escape_inline(str)
        sanitize_for_pdf(str)
          .gsub('&', '&amp;')
          .gsub('<', '&lt;')
          .gsub('>', '&gt;')
      end

      # Built-in PDF Type1 fonts (Helvetica/Courier) use Windows-1252 encoding.
      private def sanitize_for_pdf(str)
        str.unicode_normalize(:nfc)
          .encode('Windows-1252', invalid: :replace, undef: :replace, replace: '?')
          .encode('UTF-8')
      end
    end
  end
end
