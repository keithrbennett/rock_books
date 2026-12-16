# frozen_string_literal: true

require 'pathname'

module RockBooks
  module Release
    # Reads and edits the version and the release notes' headings, which are:
    #
    #   ### v0.14.0 (Unreleased)    changes since the last release; at most one
    #   ### v0.13.0 (2026-12-13)    a release (those before v0.13.0 have no date)
    module ReleaseMetadata
      ROOT = Pathname.new(__dir__).join('../..').expand_path
      VERSION_FILE = 'lib/rock_books/version.rb'
      NOTES_FILE = 'RELEASE_NOTES.md'
      RELEASE_GEM_DIR = Pathname.new('pkg/release').freeze

      # At least MAJOR.MINOR.PATCH, dot-separated. Gem::Version does the rest.
      VERSION_SHAPE = /\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*/
      VERSION_LINE = /^([ \t]*VERSION[ \t]*=[ \t]*)(['"])([^'"\r\n]+)\2/

      NOT_UNRELEASED = /(?![ \t]+\(unreleased\))/i
      # What follows the version: end of line, or whitespace and anything.
      HEADING_TAIL = /(?:[ \t]+[^\r\n]*)?\r?$/
      RELEASE_DATE = /[ \t]+\(\d{4}-\d{2}-\d{2}\)/
      UNRELEASED_HEADING = /^### v(?<version>#{VERSION_SHAPE})[ \t]+\(unreleased\)[ \t]*\r?$/i
      RELEASE_HEADING = /^### v(?<version>#{VERSION_SHAPE})#{NOT_UNRELEASED}#{HEADING_TAIL}/
      SECTION_HEADING = /^\#{1,3}(?:[ \t]|\r?$)/

      # Lines that are not release notes: subheadings, blank lines, empty list items (or ones
      # with only a task checkbox), and horizontal rules.
      NON_CONTENT = [
        /\A {0,3}\#{4,6}(?:[ \t]|\r?$)/,
        /\A\s*(?:(?:[-*+]|\d+[.)])(?:[ \t]+\[[ xX]\])?)?\s*\z/,
        /\A {0,3}([-*_])(?:[ \t]*\1){2,}\s*\z/,
      ].freeze

      # A fenced code block, possibly starting in a list item. As in Markdown, an unclosed one
      # runs to the end of the file, and only a tilde fence allows backticks after the marker.
      FENCED_CODE = /
        ^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*
        (?<fence>(?<mark>`)`{2,}(?=[^`\n]*$)|(?<mark>~)~{2,})[^\n]*(?:\n|\z)
        (?<body>.*?)
        (?:^[ \t]*\k<fence>\k<mark>*[ \t]*\r?$|\z)
      /mx
      # As in Markdown, a comment that starts a line runs to "-->" or, if unterminated, to the
      # end of the file. One that starts mid-line must close before the next blank line, so a
      # literal `<!--` in prose does not hide the sections after it.
      HTML_COMMENT = /^ {0,3}<!--.*?(?:-->|\z)|<!--(?:(?!\n[ \t]*\r?\n).)*?-->/m
      # One alternation, so whichever construct opens first wins (a comment marker inside a
      # code block is code, and a fence inside a comment is a comment).
      CODE_OR_COMMENT = /#{FENCED_CODE}|#{HTML_COMMENT}/

      class << self
        def release_gem_path(version)
          RELEASE_GEM_DIR.join("rock_books-#{version}.gem")
        end

        # A version is valid only if RubyGems accepts it AND Gem::Version#to_s, which names the
        # built gem file, reproduces it verbatim, so that the file name matches VERSION and the
        # tag. This rejects, for example, "0.14.0-rc.1", which becomes "0.14.0.pre.rc.1".
        def valid_version?(version)
          version.match?(/\A#{VERSION_SHAPE}\z/) && Gem::Version.correct?(version) &&
            Gem::Version.new(version).to_s == version
        end

        # Returns nil unless there is exactly one VERSION assignment.
        def version_from(source)
          versions = source.scan(VERSION_LINE).map(&:last)
          versions.first if versions.one?
        end

        def replace_version(source, version)
          source.sub(VERSION_LINE) do
            match = Regexp.last_match
            "#{match[1]}#{match[2]}#{version}#{match[2]}"
          end
        end

        # Whether the notes have a finalized, dated heading for the version. The
        # version must be a whole token: "### v0.14.0.pre.1" is not a heading for 0.14.0.
        def release_heading?(notes, version)
          mask_code_and_comments(notes).match?(release_heading_pattern(version))
        end

        def release_section_content?(notes, version)
          section_content?(notes, release_heading_pattern(version))
        end

        def unreleased_content?(notes)
          section_content?(notes, UNRELEASED_HEADING)
        end

        def latest_released_version(notes)
          mask_code_and_comments(notes).to_enum(:scan, RELEASE_HEADING)
            .map { Regexp.last_match[:version] }
            .select { |version| valid_version?(version) }
            .map { |version| Gem::Version.new(version) }
            .max
        end

        # The unreleased headings, as [version, range] pairs; the range is the heading line's
        # position in the notes, without its line ending.
        def unreleased_headings(notes)
          mask_code_and_comments(notes).to_enum(:scan, UNRELEASED_HEADING).map do
            match = Regexp.last_match
            [match[:version], match.begin(0)...(match.end(0) - (match[0].end_with?("\r") ? 1 : 0))]
          end
        end

        # The character index of the finalized, dated heading for the version, or nil if absent.
        def release_heading_index(notes, version)
          mask_code_and_comments(notes).index(release_heading_pattern(version))
        end

        private def release_heading_pattern(version)
          /^### v#{Regexp.escape(version)}#{RELEASE_DATE}#{HEADING_TAIL}/
        end

        private def section_content?(notes, heading_pattern)
          lines = mask_code_and_comments(notes).lines
          heading_index = lines.index { |line| line.match?(heading_pattern) }
          return false unless heading_index

          lines.drop(heading_index + 1)
            .take_while { |line| !line.match?(SECTION_HEADING) }
            .any? { |line| NON_CONTENT.none? { |pattern| line.match?(pattern) } }
        end

        # Overwrites text in which a "###" line is not a heading, one character for another so
        # that positions still apply to the original. Code becomes "x"s, since it counts as
        # notes; comments and empty code blocks become blank.
        private def mask_code_and_comments(notes)
          notes.gsub(CODE_OR_COMMENT) do |text|
            has_code = Regexp.last_match[:body]&.match?(/\S/)
            text.gsub(/\S/, has_code ? 'x' : ' ')
          end
        end
      end
    end
  end
end
