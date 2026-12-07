# frozen_string_literal: true

require 'pathname'

module RockBooks
  class MarkdownFileFinder
    EXCLUDED_DIRS = %w[
      rockbooks-reports
      node_modules
    ].freeze

    MarkdownFile = Struct.new(:source_path, :relative_path, :relative_dir, :basename, keyword_init: true)

    # Finds all .md files under input_dir, excluding hidden directories,
    # EXCLUDED_DIRS, and output_dir (only when output_dir is a strict descendant
    # of input_dir). Returns MarkdownFile structs sorted by relative_path.
    def self.find(input_dir, output_dir: nil)
      return [] if input_dir.nil? || !Dir.exist?(input_dir)

      root = Pathname.new(resolve_existing(input_dir))
      excluded_output = nil
      if output_dir
        candidate = Pathname.new(resolve_existing(output_dir))
        excluded_output = candidate if strict_descendant?(candidate, root)
      end

      Dir.glob('**/*.md', base: root.to_s).each_with_object([]) do |rel_path, results|
        path = File.join(root.to_s, rel_path)
        next unless File.file?(path)

        full_path = Pathname.new(path)
        next if excluded_output && inside_directory?(full_path, excluded_output)

        relative = Pathname.new(rel_path)
        dir_parts = relative.dirname.to_s.split('/').reject { |part| part == '.' }
        next if dir_parts.any? { |part| part.start_with?('.') || EXCLUDED_DIRS.include?(part) }

        relative_dir = dir_parts.join(File::SEPARATOR)
        results << MarkdownFile.new(
          source_path:   path,
          relative_path: rel_path,
          relative_dir:  relative_dir,
          basename:      File.basename(path, '.md')
        )
      end.sort_by(&:relative_path)
    end

    def self.resolve_existing(path)
      File.exist?(path) ? File.realpath(path) : File.expand_path(path)
    end
    private_class_method :resolve_existing

    def self.strict_descendant?(path, directory)
      relative = path.relative_path_from(directory).to_s
      relative != '.' && relative != '..' && !relative.start_with?('../')
    rescue ArgumentError
      false
    end
    private_class_method :strict_descendant?

    def self.inside_directory?(path, directory)
      relative = path.relative_path_from(directory).to_s
      relative == '.' || (relative != '..' && !relative.start_with?('../'))
    rescue ArgumentError
      false
    end
    private_class_method :inside_directory?
  end
end
