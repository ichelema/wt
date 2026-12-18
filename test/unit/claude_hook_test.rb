# frozen_string_literal: true

require "test_helper"
require "stringio"

# The parts of `wt hook` that need no repository: the cut of the report and the closed streams.
class ClaudeHookUnitTest < Minitest::Test
  # Claude Code cuts the output of a hook after 10,000 characters: the lines stop at 8000 bytes,
  # with their line breaks.
  def test_a_report_within_the_limit_stays_whole
    lines = Array.new(80) { "x" * 99 }

    assert_equal lines, limit(lines)
  end

  def test_a_longer_report_ends_with_the_count_of_the_lines_left_out
    lines = Array.new(81) { "x" * 99 }

    assert_equal [*lines.first(80), "... 1 more lines: run 'wt status'"], limit(lines)
    # The limit counts bytes, not characters.
    lines = Array.new(200) { "é" * 50 }

    assert_equal [*lines.first(79), "... 121 more lines: run 'wt status'"], limit(lines)
    assert_equal ["... 2 more lines: run 'wt status'"], limit(["x" * 8000, "y"])
  end

  def test_a_closed_stdin_is_no_command
    stdin, writer = IO.pipe
    writer.close
    stdin.close
    stderr = StringIO.new

    assert_equal 0, Wt::ClaudeHook.main(["pre-tool-use"], stdin:, stdout: StringIO.new, stderr:)
    assert_empty stderr.string
  end

  # The pipe of stderr is closed: the exit status is the only answer, without an exception.
  def test_a_closed_output_leaves_the_exit_status
    reader, stderr = IO.pipe
    reader.close

    assert_equal 64, Wt::ClaudeHook.main(["stop"], stdin: StringIO.new, stdout: StringIO.new, stderr:)
  ensure
    stderr&.close
  end

  private

  def limit(lines) = Wt::ClaudeHook.send(:limit, lines)
end
