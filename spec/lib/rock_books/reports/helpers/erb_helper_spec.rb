# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tmpdir'
require_relative '../../../../../lib/rock_books/reports/helpers/erb_helper'

RSpec.describe ErbHelper do
  # The template cache is shared across the suite; this drops a template from it, so an
  # example can see the template's first use.
  def forget_template(path)
    described_class.instance_variable_get(:@templates).delete(File.join(described_class::TEMPLATES_DIR, path))
  end

  it 'reads and compiles a template once, then reuses it with new data' do
    path = 'text/_receipt_section.txt.erb'
    forget_template(path)
    allow(File).to receive(:read).and_call_original
    expect(File).to receive(:read).with(File.join(described_class::TEMPLATES_DIR, path)).once
      .and_call_original
    expect(ERB).to receive(:new).once.and_call_original

    render = ->(name) { described_class.render_hashes(path, { name: name, list: [] }, {}) }
    expect(render.('Missing')).to include('Missing')
    second = render.('Unused')
    expect(second).to include('Unused')
    expect(second).not_to include('Missing')
  end

  # The specs below point TEMPLATES_DIR at temporary directories; a cache keyed only by
  # relative filespec would serve one directory's template for another.
  it 'compiles a template separately for each templates directory' do
    Dir.mktmpdir do |dir_a|
      Dir.mktmpdir do |dir_b|
        File.write(File.join(dir_a, 'dir_spec.txt.erb'), 'A')
        File.write(File.join(dir_b, 'dir_spec.txt.erb'), 'B')
        render = ->(dir) do
          stub_const('ErbHelper::TEMPLATES_DIR', dir)
          described_class.render_hashes('dir_spec.txt.erb', {}, {})
        end
        expect(render.(dir_a)).to eq('A')
        expect(render.(dir_b)).to eq('B')
        expect(render.(dir_a)).to eq('A')
      end
    end
  end

  it 'gives every bundled template its own output variable' do
    templates = Dir.glob('**/*.erb', base: described_class::TEMPLATES_DIR)
    expect(templates).not_to be_empty
    names = templates.map { |path| described_class.output_variable_name(path) }
    expect(names.uniq.size).to eq(templates.size)
  end

  # Escapes are written with _, so a literal _ must be escaped too, or a path that
  # looks like an escape sequence would collide with the path it encodes.
  it 'gives paths that differ only in escaped characters different output variables' do
    paths = ['a/b.erb', 'a_b.erb', 'a-b.erb', 'a_2f_b.erb', 'a_2f__b.erb']
    names = paths.map { |path| described_class.output_variable_name(path) }
    expect(names.uniq.size).to eq(paths.size)
  end

  # render_binding evaluates the inner template in the outer one's binding, as
  # journal.txt.erb does with text/_totals.txt.erb. The two templates below,
  # nest-spec/page.txt.erb and nest_spec/page.txt.erb, share the base name "page" and
  # differ only in "-" versus "_". Both earlier ways of naming the output variable
  # (from the base name alone, and from the path with every non-word character
  # replaced by "_") gave them the same variable, so the inner render discarded the
  # outer one's output so far. Rendering twice also covers the cached templates.
  it 'renders cached templates nested in one another without losing output' do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'nest-spec'))
      FileUtils.mkdir_p(File.join(dir, 'nest_spec'))
      File.write(File.join(dir, 'nest-spec', 'page.txt.erb'),
        "OUTER-START\n<%= render_binding.('nest_spec/page.txt.erb', binding) %>\nOUTER-END\n")
      File.write(File.join(dir, 'nest_spec', 'page.txt.erb'), "INNER(<%= value %>)\n")
      stub_const('ErbHelper::TEMPLATES_DIR', dir)

      render = ->(value) do
        described_class.render_hashes('nest-spec/page.txt.erb',
          { value: value, render_binding: described_class.method(:render_binding) }, {})
      end
      # The cache is keyed by the filespec read, so these entries for a temporary
      # directory can never be served to another example.
      expect(render.('X')).to eq("OUTER-START\nINNER(X)\n\nOUTER-END\n")
      expect(render.('Y')).to eq("OUTER-START\nINNER(Y)\n\nOUTER-END\n")
    end
  end
end
