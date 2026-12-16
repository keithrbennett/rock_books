# frozen_string_literal: true

require 'tmpdir'
require 'uri'
require_relative '../spec_helper'
require_relative '../../scripts/docs/sample_index_screenshot'

# Chrome and ImageMagick are faked: the specs check what is run, not the image.
RSpec.describe RockBooks::Docs::SampleIndexScreenshot do
  subject(:screenshot) { described_class.new(root: root) }

  let(:root) { Pathname.new(File.realpath(Dir.mktmpdir)) }
  let(:page) { root.join(described_class::PAGE) }
  let(:image) { root.join(described_class::IMAGE) }
  let(:digest_file) { root.join(described_class::DIGEST_FILE) }
  let(:html) do
    "<!-- RBCreator: \"RockBooks v0.13.0 (url)\" -->\n<h4>by RockBooks version 0.13.0 (url)</h4>\n"
  end
  # What ImageMagick reports as the bounds of the content: 907 wide, 1159 high, from (147, 44).
  let(:content_bounds) { '907x1159+147+44' }
  let(:commands) { [] }
  let(:png_bytes) { "#{described_class::PNG_SIGNATURE}image#{described_class::PNG_END}".b }
  # What ImageMagick writes, and whether it succeeds.
  let(:converted_bytes) { png_bytes }
  let(:conversion_succeeds) { true }
  let(:pictured_pages) { [] }
  # The only directory on the PATH, so that only the programs installed here are found.
  let(:bin_dir) { root.join('bin').tap(&:mkpath) }

  around do |example|
    saved = ENV.to_h
    example.run
  ensure
    ENV.replace(saved)
  end

  before do
    ENV['PATH'] = bin_dir.to_s
    ENV.delete('CHROME')
    stub_const("#{described_class}::MAC_CHROME", root.join('none').to_s)
    page.dirname.mkpath
    page.write(html)
  end

  after { root.rmtree }

  # Installs an empty program with this name in bin_dir, and returns its path.
  def install(name)
    bin_dir.join(name).tap do |file|
      file.write('')
      file.chmod(0o755)
    end
  end

  def path_from_url(url) = URI::DEFAULT_PARSER.unescape(url.delete_prefix('file://'))

  # Installs Chrome and ImageMagick, and fakes running them: records the commands, and writes
  # what they would.
  def fake_commands
    install('google-chrome')
    install('magick')
    success = instance_double(Process::Status, success?: true)
    allow(Open3).to receive(:capture3) do |*cmd|
      commands << cmd
      if cmd.first == 'google-chrome'
        pictured_pages << File.read(path_from_url(cmd.last))
        File.write(cmd.find { |arg| arg.start_with?('--screenshot=') }.delete_prefix('--screenshot='), 'shot')
        ['', '', success]
      elsif cmd.include?('info:')
        [content_bounds, '', success]
      else
        # Writes part of the output even if it fails, as an interrupted run would.
        File.binwrite(cmd.last.delete_prefix('PNG8:'), converted_bytes)
        status = conversion_succeeds ? success : instance_double(Process::Status, success?: false)
        ['', 'convert: interrupted', status]
      end
    end
  end

  def write_current_image
    image.dirname.mkpath
    image.binwrite(png_bytes)
    digest_file.write("#{screenshot.page_digest}\n")
  end

  def take(**)
    capture_output(swallow_exit: true) { screenshot.call(**) }
  end

  describe '#page_html' do
    it 'replaces the version with x.y.z, on the page and in its metadata' do
      expect(screenshot.page_html).to eq(
        "<!-- RBCreator: \"RockBooks vx.y.z (url)\" -->\n<h4>by RockBooks version x.y.z (url)</h4>\n"
      )
    end

    it 'keeps x.y.z unchanged when the sample page already uses the placeholder' do
      page.write(html.gsub('0.13.0', 'x.y.z'))
      expect(screenshot.page_html).to eq(
        "<!-- RBCreator: \"RockBooks vx.y.z (url)\" -->\n<h4>by RockBooks version x.y.z (url)</h4>\n"
      )
    end

    it 'does not rewrite non-version words or capture trailing periods' do
      page.write('<p>RockBooks version of reports. RockBooks versatile. RockBooks version x.y.z2. ' \
                 "RockBooks version 0.13.0.</p>\n")
      expect(screenshot.page_html).to eq(
        '<p>RockBooks version of reports. RockBooks versatile. RockBooks version x.y.z2. ' \
        "RockBooks version x.y.z.</p>\n"
      )
    end
  end

  describe '#current?' do
    before { write_current_image }

    it 'is true when the image was taken of the page' do
      expect(screenshot).to be_current
    end

    it 'is still true when only the version changed' do
      page.write(html.gsub('0.13.0', '0.14.0'))
      expect(screenshot).to be_current
    end

    it 'is false when the page changed otherwise' do
      page.write("#{html}<p>A new button</p>\n")
      expect(screenshot).not_to be_current
    end

    it 'is false without the image, the digest, or the page' do
      [image, digest_file, page].each do |file|
        content = file.binread
        file.delete
        expect(screenshot).not_to be_current, "with no #{file.basename}"
        file.binwrite(content)
      end
    end

    it 'is false if the image is not a PNG' do
      image.write('not a png')
      expect(screenshot).not_to be_current
    end

    it 'is false if the image is truncated' do
      [png_bytes[0...-1], described_class::PNG_SIGNATURE, ''].each do |bytes|
        image.binwrite(bytes)
        expect(screenshot).not_to be_current, "with #{bytes.inspect}"
      end
    end
  end

  describe '#call' do
    before { fake_commands }

    it 'takes the screenshot of the x.y.z page, trims it, and stores the digest' do
      _result, out, _err = take

      chrome_cmd, bounds_cmd, crop_cmd = commands
      expect(chrome_cmd).to include('--headless', '--window-size=1247,3000')
      expect(chrome_cmd.last).to start_with('file:///').and end_with('/index.html')
      expect(bounds_cmd).to include('%@', 'info:')
      # The content's top and height, and the bottom margin: 44 + 1159 + 40.
      expect(crop_cmd).to include('1247x1243+0+0')
      expect(image.binread).to eq(png_bytes)
      expect(image.dirname.children).to contain_exactly(image, digest_file)
      expect(digest_file.read).to eq("#{screenshot.page_digest}\n")
      expect(screenshot).to be_current
      expect(out).to include("Wrote #{described_class::IMAGE}")
    end

    it 'pictures the page with x.y.z as its version' do
      take
      expect(pictured_pages).to eq([screenshot.page_html])
    end

    it 'escapes the URL of a page in a directory whose name needs it' do
      tmp_dir = root.join('temp #1 100%').tap(&:mkpath)
      ENV['TMPDIR'] = tmp_dir.to_s
      take
      url = commands.first.last
      expect(url).to start_with("file://#{root}/temp%20%231%20100%25/")
      expect(pictured_pages).to eq([screenshot.page_html])
    end

    context 'when ImageMagick is interrupted' do
      let(:conversion_succeeds) { false }
      let(:converted_bytes) { described_class::PNG_SIGNATURE[0, 4] }

      it 'keeps the image and digest, and leaves no partial image' do
        write_current_image
        result, _out, err = take(force: true)
        expect(result).to be_a(SystemExit)
        expect(err).to include('convert: interrupted')
        expect(image.binread).to eq(png_bytes)
        expect(image.dirname.children).to contain_exactly(image, digest_file)
        expect(screenshot).to be_current
      end
    end

    context 'when ImageMagick writes something other than a PNG' do
      let(:converted_bytes) { 'not a png' }

      it 'fails without writing the image or digest' do
        result, _out, err = take
        expect(result).to be_a(SystemExit)
        expect(err).to include('did not write a PNG image')
        expect(image.dirname.children).to be_empty
        expect(digest_file).not_to exist
      end
    end

    it 'does nothing if the image is of the current page' do
      take
      commands.clear
      _result, out, _err = take
      expect(commands).to be_empty
      expect(out).to include('is up to date')
    end

    it 'retakes the screenshot with force' do
      take
      commands.clear
      take(force: true)
      expect(commands.size).to eq(3)
    end

    context 'when the page is taller than the window' do
      let(:content_bounds) { '907x2990+147+44' }

      it 'fails' do
        result, _out, err = take
        expect(result).to be_a(SystemExit)
        expect(err).to include('taller than the 3000-pixel window')
        expect(digest_file).not_to exist
      end
    end

    context 'when ImageMagick reports unexpected bounds' do
      let(:content_bounds) { 'garbage' }

      it 'fails' do
        _result, _out, err = take
        expect(err).to include('Unexpected bounds')
      end
    end

    it 'fails without the page' do
      page.delete
      _result, _out, err = take
      expect(err).to include('bin/regenerate-sample-reports')
      expect(commands).to be_empty
    end
  end

  describe 'finding the programs' do
    it 'finds Chrome or Chromium on the PATH' do
      install('chromium')
      expect(screenshot.send(:chrome)).to eq('chromium')
    end

    it 'prefers CHROME' do
      install('chromium')
      ENV['CHROME'] = install('my-chrome').to_s
      expect(screenshot.send(:chrome)).to eq(ENV.fetch('CHROME'))
    end

    it 'fails if CHROME is not an executable program, rather than use another browser' do
      install('chromium')
      ['', 'missing-chrome', root.join('none').to_s, bin_dir.to_s].each do |configured|
        ENV['CHROME'] = configured
        finder = described_class.new(root: root)
        _result, _out, err = capture_output(swallow_exit: true) { finder.send(:chrome) }
        expect(err).to include("CHROME is #{configured.inspect}, which is not an executable program")
      end
    end

    it 'accepts a program name on the PATH as CHROME' do
      ENV['CHROME'] = install('my-chrome').basename.to_s
      expect(screenshot.send(:chrome)).to eq('my-chrome')
    end

    it 'fails without Chrome' do
      _result, _out, err = capture_output(swallow_exit: true) { screenshot.send(:chrome) }
      expect(err).to include('Chrome or Chromium not found')
    end

    it 'finds ImageMagick 7 or 6' do
      install('convert')
      expect(screenshot.send(:image_magick)).to eq(['convert'])
      install('magick')
      expect(described_class.new(root: root).send(:image_magick)).to eq(['magick'])
    end

    it 'fails without ImageMagick' do
      _result, _out, err = capture_output(swallow_exit: true) { screenshot.send(:image_magick) }
      expect(err).to include('ImageMagick not found')
    end
  end
end
