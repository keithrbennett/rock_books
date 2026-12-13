# frozen_string_literal: true

require 'open3'
require 'shellwords'

module RockBooks
  module Release
    # Runs external commands (given as arrays) for the release scripts, which stop at the first
    # problem: a command that fails, or is not found, prints an error and exits with status 1.
    module CommandExecution
      # Returns the command's stripped stdout.
      def run_command(cmd)
        stdout, stderr, status = Open3.capture3(*cmd)
        unless status.success?
          detail = stderr.strip.empty? ? '' : "\n#{stderr.strip}"
          abort_with("Command failed: #{Shellwords.join(cmd)}#{detail}")
        end
        stdout.strip
      rescue Errno::ENOENT
        abort_with("Command not found: #{Shellwords.join(cmd)}")
      end

      # Runs a command attached to the current terminal, e.g. `gh run watch`.
      def run_interactive(cmd)
        puts "→ #{Shellwords.join(cmd)}"
        $stdout.flush
        result = Kernel.system(*cmd)
        abort_with("Command not found: #{Shellwords.join(cmd)}") if result.nil?
        abort_with("Command failed: #{Shellwords.join(cmd)}") unless result
      end

      def abort_with(message)
        warn "ERROR: #{message}"
        exit 1
      end
    end
  end
end
