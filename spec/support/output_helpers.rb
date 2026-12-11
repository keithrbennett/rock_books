# frozen_string_literal: true

require 'stringio'

# Shared test helpers for capturing or suppressing output on stdout/stderr (adapted
# from cov-loupe). They do not touch input ($stdin), hence the *_output names.
module TestOutputHelpers
  # Redirect stdout and stderr for the duration of the block.
  # Returns [block_return_value, stdout_string, stderr_string].
  def capture_output(swallow_exit: false)
    old_out, old_err = $stdout, $stderr
    $stdout = StringIO.new(String.new(encoding: Encoding::UTF_8))
    $stderr = StringIO.new(String.new(encoding: Encoding::UTF_8))
    result = begin
      yield
    rescue SystemExit => e
      raise unless swallow_exit

      e
    end
    [result, $stdout.string, $stderr.string]
  ensure
    $stdout = old_out
    $stderr = old_err
  end

  # Redirect stdout and stderr to File::NULL for the duration of the block.
  # Uses a real File (not StringIO) so libraries like TTY::Screen/ProgressBar work cleanly.
  def suppress_output
    old_out, old_err = $stdout, $stderr
    File.open(File::NULL, 'w') do |dev_null|
      $stdout = dev_null
      $stderr = dev_null
      yield
    end
  ensure
    $stdout = old_out
    $stderr = old_err
  end

  # Capture only stderr for the duration of the block.
  def capture_stderr(&)
    _result, _out, err = capture_output(swallow_exit: true, &)
    err
  end
end
