# frozen_string_literal: true

require 'optparse'
require 'pathname'

require_relative '../version'
require_relative '../reports/markdown_processor'
require_relative '../reports/helpers/markdown_file_finder'

module RockBooks
  class Mkdown2Pdf
    InputEntry = Struct.new(:source_path, :relative_dir, :basename, keyword_init: true)

    def self.run(argv, stdout: $stdout, stderr: $stderr)
      new(argv, stdout: stdout, stderr: stderr).run
    end

    def initialize(argv, stdout: $stdout, stderr: $stderr)
      @argv = argv.dup
      @stdout = stdout
      @stderr = stderr
      @options = {
        pdf:        false,
        html:       false,
        output_dir: nil,
        force:      false,
        quiet:      false,
      }
    end

    def run
      parser = build_option_parser
      begin
        parser.parse!(@argv)
      rescue OptionParser::ParseError => e
        @stderr.puts "Error: #{e.message}"
        @stderr.puts parser unless @early_exit
        return 1
      end

      return 0 if @early_exit

      if @argv.empty?
        @stderr.puts 'Error: Please specify one or more Markdown files or directories.'
        @stderr.puts parser
        return 1
      end

      return 1 unless validate_output_dir

      # Default to PDF if no format flag was provided.
      @options[:pdf] = true if !@options[:pdf] && !@options[:html]

      entries = collect_inputs(@argv)
      return 1 if entries.nil?

      if entries.empty?
        @stdout.puts 'No Markdown (.md) files found.' unless @options[:quiet]
        return 0
      end

      return 1 unless validate_targets(entries)

      process_entries(entries) ? 0 : 1
    end

    private def build_option_parser
      OptionParser.new do |opts|
        opts.banner = 'Usage: mkdown2pdf [options] <file-or-dir> [...]'
        opts.separator ''
        opts.separator 'Render Markdown (.md) files to PDF and/or HTML.'
        opts.separator 'By default, outputs PDF alongside each input file and skips up-to-date outputs.'
        opts.separator ''
        opts.separator 'Options:'

        opts.on('--pdf', 'Generate PDF output (default)') do
          @options[:pdf] = true
        end

        opts.on('--html', 'Generate HTML output') do
          @options[:html] = true
        end

        opts.on('--both', 'Generate both PDF and HTML output') do
          @options[:pdf] = true
          @options[:html] = true
        end

        opts.on('-o', '--output-dir DIR',
          'Write outputs into DIR (directories mirror subdirs; explicit files go in DIR)') do |dir|
          @options[:output_dir] = dir
        end

        opts.on('-f', '--force', 'Re-render even when output is newer than the source file') do
          @options[:force] = true
        end

        opts.on('-q', '--quiet', 'Suppress progress output') do
          @options[:quiet] = true
        end

        opts.on('-v', '--version', 'Show version') do
          @stdout.puts "mkdown2pdf (rock_books #{RockBooks::VERSION})"
          @early_exit = true
        end

        opts.on('-h', '--help', 'Show this help message') do
          @stdout.puts opts
          @early_exit = true
        end
      end
    end

    private def collect_inputs(paths)
      entries = []

      paths.each do |path|
        unless File.exist?(path)
          @stderr.puts "Error: Path not found: #{path}"
          return nil
        end

        if File.directory?(path)
          found = MarkdownFileFinder.find(path, output_dir: @options[:output_dir])
          found.each do |md_file|
            entries << InputEntry.new(
              source_path:  md_file.source_path,
              relative_dir: md_file.relative_dir,
              basename:     md_file.basename
            )
          end
        else
          entries << InputEntry.new(
            source_path:  path,
            relative_dir: '',
            basename:     File.basename(path, File.extname(path))
          )
        end
      end

      entries.uniq { |entry| canonical_path(entry.source_path) }
    end

    private def validate_output_dir
      out = @options[:output_dir]
      return true if out.nil?

      if out.strip.empty?
        @stderr.puts 'Error: Output directory cannot be empty.'
        return false
      end

      if (File.exist?(out) || File.symlink?(out)) && !File.directory?(out)
        @stderr.puts "Error: Output path exists and is not a directory: #{out}"
        return false
      end

      true
    end

    private def canonical_path(path)
      expanded = Pathname.new(File.expand_path(path))
      return File.realpath(expanded.to_s) if expanded.exist?

      trailing = []
      current = expanded
      until current.exist? || current == current.parent
        trailing.unshift(current.basename.to_s)
        current = current.parent
      end
      base = current.exist? ? File.realpath(current.to_s) : current.to_s
      File.join(base, *trailing)
    end

    private def validate_targets(entries)
      seen_targets = {}
      source_paths = entries.map(&:source_path)
      canonical_sources = entries.each_with_object({}) do |entry, map|
        map[canonical_path(entry.source_path)] = entry.source_path
      end

      selected_exts = []
      selected_exts << 'pdf' if @options[:pdf]
      selected_exts << 'html' if @options[:html]

      entries.each do |entry|
        selected_exts.each do |ext|
          target_path = target_path_for(entry, ext)

          if File.symlink?(target_path)
            @stderr.puts "Error: Refusing to write through symlink: #{target_path}"
            return false
          end

          canonical_target = canonical_path(target_path)
          overwrites_source = canonical_sources.key?(canonical_target) ||
            (File.exist?(target_path) && source_paths.any? do |src|
              File.identical?(src, target_path)
            end)

          if overwrites_source
            @stderr.puts "Error: Refusing to overwrite source file: #{target_path}"
            return false
          end

          if seen_targets.key?(canonical_target)
            @stderr.puts "Error: Output collision for #{target_path} (from #{seen_targets[canonical_target]} and #{entry.source_path})"
            return false
          end

          seen_targets[canonical_target] = entry.source_path
        end
      end

      true
    end

    private def process_entries(entries)
      all_ok = true

      entries.each do |entry|
        pdf_path = @options[:pdf] ? target_path_for(entry, 'pdf') : nil
        html_path = @options[:html] ? target_path_for(entry, 'html') : nil

        need_pdf = pdf_path && !up_to_date?(entry.source_path, pdf_path)
        need_html = html_path && !up_to_date?(entry.source_path, html_path)

        log("Skipped (up-to-date): #{pdf_path}") if pdf_path && !need_pdf
        log("Skipped (up-to-date): #{html_path}") if html_path && !need_html
        next unless need_pdf || need_html

        begin
          content = File.read(entry.source_path, encoding: 'bom|utf-8')
          unless content.valid_encoding?
            raise Encoding::InvalidByteSequenceError,
              'invalid byte sequence in UTF-8'
          end
        rescue => e
          @stderr.puts "Error: #{entry.source_path}: #{e.message}"
          all_ok = false
          next
        end

        if need_pdf
          begin
            MarkdownProcessor.render_pdf(pdf_path, content, { Title: entry.basename })
            log("Wrote: #{pdf_path}")
          rescue => e
            @stderr.puts "Error (PDF): #{entry.source_path}: #{e.message}"
            all_ok = false
          end
        end

        next unless need_html

        begin
          MarkdownProcessor.render_html(html_path, content, title: entry.basename)
          log("Wrote: #{html_path}")
        rescue => e
          @stderr.puts "Error (HTML): #{entry.source_path}: #{e.message}"
          all_ok = false
        end
      end

      all_ok
    end

    private def target_path_for(entry, ext)
      filename = "#{entry.basename}.#{ext}"
      if @options[:output_dir]
        fragments = [@options[:output_dir]]
        fragments << entry.relative_dir unless entry.relative_dir.empty?
        fragments << filename
        File.join(*fragments)
      else
        File.join(File.dirname(entry.source_path), filename)
      end
    end

    private def up_to_date?(source_path, target_path)
      return false if @options[:force]
      return false unless File.file?(target_path)

      File.mtime(target_path) >= File.mtime(source_path)
    end

    private def log(message)
      @stdout.puts(message) unless @options[:quiet]
    end
  end
end
