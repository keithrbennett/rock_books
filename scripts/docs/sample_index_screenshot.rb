# frozen_string_literal: true

require 'digest'
require 'erb'
require 'fileutils'
require 'pathname'
require 'tmpdir'
require_relative '../release/command_execution'

module RockBooks
  module Docs
    # Takes the screenshot of the sample report index page that README.md and REPORTS.md show,
    # using headless Chrome and ImageMagick.
    #
    # The page is pictured with its version replaced by x.y.z, so that the image does not change
    # with every release. The SHA256 of that page is stored next to the image, so that a changed
    # page can be detected (as bin/pre-release-check does) without Chrome, and the screenshot is
    # retaken only when the page has changed: screenshots differ slightly between Chrome versions
    # and machines, so retaking it otherwise would only add a changed image to the repository.
    #
    # Any change to the page's HTML counts, even one the screenshot cannot show, such as in the
    # collapsed lists. Telling those apart would need a fragile model of the page; retaking the
    # screenshot then usually reproduces the same image, so that only the digest changes.
    class SampleIndexScreenshot
      include Release::CommandExecution

      ROOT = Pathname.new(__dir__).join('../..').expand_path
      PAGE = 'sample_data/minimal/rockbooks-reports/html/index.html'
      IMAGE = 'assets/doc-images/sample-index-html.png'
      DIGEST_FILE = "#{IMAGE}.sha256".freeze
      # As in the reports: "RockBooks version x.y.z" (or a real version) on the page,
      # "RockBooks vx.y.z" in its metadata. Normalized so any real version becomes x.y.z.
      VERSION_TEXT = /(RockBooks (?:version |v))(?:x\.y\.z(?!\w)|\d(?:[\w.]*\w)?)/
      WIDTH = 1247
      # Taller than the page, which is then trimmed to its content and BOTTOM_MARGIN.
      WINDOW_HEIGHT = 3000
      BOTTOM_MARGIN = 40
      CHROME_COMMANDS = %w[google-chrome google-chrome-stable chromium chromium-browser].freeze
      MAC_CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
      # How every PNG file starts, and ends: with its empty IEND chunk, so that a truncated image
      # is not taken for a complete one.
      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      PNG_END = "\0\0\0\0IEND\xAEB`\x82".b.freeze

      def initialize(root: ROOT)
        @root = Pathname.new(root)
      end

      # The index page as pictured: with x.y.z as the version.
      def page_html
        @root.join(PAGE).read(encoding: 'UTF-8').gsub(VERSION_TEXT, '\1x.y.z')
      end

      def page_digest = Digest::SHA256.hexdigest(page_html)

      def stored_digest
        file = @root.join(DIGEST_FILE)
        file.file? ? file.read.strip : nil
      end

      # Whether the page exists, the image is a PNG, and it was taken of the current page.
      def current?
        @root.join(PAGE).file? && png?(@root.join(IMAGE)) && stored_digest == page_digest
      end

      # Takes the screenshot if the page has changed since the last one, or if force is true.
      def call(force: false)
        abort_with("#{PAGE} not found. Run bin/regenerate-sample-reports.") unless @root.join(PAGE).file?
        return puts("#{IMAGE} is up to date.") if current? && !force

        Dir.mktmpdir('rock_books-screenshot') do |dir|
          take_screenshot(Pathname.new(dir))
        end
        @root.join(DIGEST_FILE).write("#{page_digest}\n")
        puts "Wrote #{IMAGE}. Look at it before committing it."
      end

      private def take_screenshot(dir)
        page = dir.join('index.html')
        page.write(page_html)
        screenshot = dir.join('screenshot.png')
        # A separate profile, so that a running Chrome is not used or disturbed.
        run_command([chrome, '--headless', '--hide-scrollbars', '--force-device-scale-factor=1',
          '--no-first-run', "--user-data-dir=#{dir.join('profile')}",
          "--window-size=#{WIDTH},#{WINDOW_HEIGHT}", "--screenshot=#{screenshot}",
          file_url(page)])
        abort_with('Chrome did not write the screenshot.') unless screenshot.file?

        write_image(screenshot)
      end

      # Trims the screenshot and writes it, with a 256-color palette (indistinguishable here, and a
      # third of the size), to a file beside the image that replaces it only once complete. Then an
      # interrupted run cannot leave a partial image that the stored digest still calls current.
      private def write_image(screenshot)
        image = @root.join(IMAGE)
        partial = image.sub_ext('.partial.png')
        crop = "#{WIDTH}x#{cropped_height(screenshot)}+0+0"
        image.dirname.mkpath
        run_command([*image_magick, screenshot.to_s, '-crop', crop, '+repage', '-strip',
          '-dither', 'None', '-colors', '256', "PNG8:#{partial}"])
        abort_with('ImageMagick did not write a PNG image.') unless png?(partial)
        File.rename(partial, image)
      ensure
        FileUtils.rm_f(partial) if partial
      end

      # Escaped, for a temporary directory whose path has spaces, '#', '%', or the like.
      private def file_url(path)
        "file://#{path.to_s.split('/').map { |segment| ERB::Util.url_encode(segment) }.join('/')}"
      end

      private def png?(path)
        return false unless path.file? && path.size >= PNG_SIGNATURE.bytesize + PNG_END.bytesize

        File.open(path, 'rb') do |file|
          next false unless file.read(PNG_SIGNATURE.bytesize) == PNG_SIGNATURE

          file.seek(-PNG_END.bytesize, IO::SEEK_END)
          file.read == PNG_END
        end
      end

      # The height that keeps the page's content (all that differs from the background) and
      # BOTTOM_MARGIN below it.
      private def cropped_height(screenshot)
        bounds = run_command([*image_magick, screenshot.to_s, '-format', '%@', 'info:'])
        match = /\A\d+x(?<height>\d+)\+\d+\+(?<top>\d+)\z/.match(bounds)
        abort_with("Unexpected bounds of the page's content from ImageMagick: #{bounds.inspect}") unless match

        height = match[:top].to_i + match[:height].to_i + BOTTOM_MARGIN
        if height > WINDOW_HEIGHT
          abort_with("The page is taller than the #{WINDOW_HEIGHT}-pixel window; increase WINDOW_HEIGHT.")
        end
        height
      end

      # CHROME, if set, chooses the browser: it is not ignored if wrong, since screenshots differ
      # between browser versions.
      private def chrome
        @chrome ||= ENV.key?('CHROME') ? configured_chrome : installed_chrome
      end

      private def configured_chrome
        command = ENV.fetch('CHROME')
        return command if runnable?(command)

        abort_with("CHROME is #{command.inspect}, which is not an executable program.")
      end

      private def installed_chrome
        [*CHROME_COMMANDS, MAC_CHROME].find { |command| runnable?(command) } ||
          abort_with('Chrome or Chromium not found. Install one, or set CHROME to its path.')
      end

      private def runnable?(command)
        return false if command.empty?

        return executable_on_path?(command) unless command.include?('/')

        File.file?(command) && File.executable?(command)
      end

      # ImageMagick 7 is `magick`; 6 is `convert`.
      private def image_magick
        @image_magick ||= begin
          command = %w[magick convert].find { |name| executable_on_path?(name) }
          abort_with('ImageMagick not found. Install it to take the screenshot.') unless command
          [command]
        end
      end

      private def executable_on_path?(command)
        ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).any? do |dir|
          File.executable?(File.join(dir, command)) && !File.directory?(File.join(dir, command))
        end
      end
    end
  end
end
