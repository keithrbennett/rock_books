# frozen_string_literal: true

require 'erb'

module ErbHelper
  TEMPLATES_DIR = File.absolute_path(File.join(File.dirname(__FILE__), '..', 'templates'))

  # Compiled templates, keyed by the filespec each was read from (TEMPLATES_DIR joined
  # with the relative filespec), so a template is never served for another directory.
  # The templates ship with the gem and do not change while it runs, so each is read
  # and compiled once per process, on first use (so an edited template takes effect
  # only in a new process).
  #
  # Reusing an ERB object is safe: ERB#result keeps no state of its own, but evaluates
  # the compiled source in the binding it is given. What a nested render must not share
  # is the output variable (eoutvar): render_binding evaluates an inner template in the
  # outer template's binding, so if both used the same variable, the inner render would
  # overwrite the outer one's output so far. See output_variable_name.
  #
  # Rendering is not thread-safe (result_with_hash evaluates in a copy of
  # TOPLEVEL_BINDING, so every render of a template writes to the same instance
  # variable on main), and nothing renders on several threads, so the cache is not
  # locked either.
  @templates = {}

  def self.erb_template(erb_relative_filespec)
    erb_filespec = File.join(TEMPLATES_DIR, erb_relative_filespec)
    @templates[erb_filespec] ||= compile_template(erb_filespec, erb_relative_filespec)
  end

  # The instance variable a template writes its output to. Each character other than
  # an ASCII letter or digit is escaped as _<hex code>_ (e.g. text/_totals.txt.erb ->
  # @outvar_text_2f__5f_totals_2e_txt_2e_erb), which can be decoded back to the
  # relative filespec, so different filespecs never share a variable and templates
  # nested in one another never overwrite each other's output. A template that renders
  # itself under the same filespec still would.
  def self.output_variable_name(erb_relative_filespec)
    "@outvar_#{erb_relative_filespec.gsub(/[^a-zA-Z0-9]/) { |char| format('_%x_', char.ord) }}"
  end

  def self.compile_template(erb_filespec, erb_relative_filespec)
    ERB.new(File.read(erb_filespec), eoutvar: output_variable_name(erb_relative_filespec), trim_mode: '-')
  end
  private_class_method :compile_template

  def self.render_binding(erb_relative_filespec, template_binding)
    erb_template(erb_relative_filespec).result(template_binding)
  end

  # Takes 2 hashes, one with data, and the other with presentation functions/lambdas, and passes their union to ERB
  # for rendering.
  def self.render_hashes(erb_relative_filespec, data_hash, presentation_hash)
    combined_hash = (data_hash || {}).merge(presentation_hash || {})
    erb_template(erb_relative_filespec).result_with_hash(combined_hash)
  end
end
