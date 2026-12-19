# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "tmpdir"

# Lets a test choose what StopHook#run raises, in a directory that `wt hook stop` takes for a
# repository with wt init: no Git and no Unison run. Without an error both work as usual.
module RaisingStop
  def run = Thread.current[:wt_stop_error] ? raise(Thread.current[:wt_stop_error]) : super
end
Wt::StopHook.prepend(RaisingStop)

module InitializedDirectory
  def common_dir(dir) = Thread.current[:wt_stop_error] ? dir : super
end
Wt::ClaudeHook.singleton_class.prepend(InitializedDirectory)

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

    assert_equal 64, Wt::ClaudeHook.main(["session-end"], stdin: StringIO.new, stdout: StringIO.new, stderr:)
  ensure
    stderr&.close
  end

  # The lines of a stop end with the command that lists the conflicts.
  def test_the_lines_of_a_stop_name_wt_conflicts
    assert_equal ["... 2 more lines: run 'wt conflicts --all'"], Wt::ClaudeHook.send(:limit, ["x" * 8000, "y"], more: "wt conflicts --all")
  end

  # Stop never exits with 2 for a failure (readings approved with the plan of ICH-779, R8): Ctrl-C
  # and the timeout of the hook, and the lock of another wt, say nothing; an error of wt and any
  # other failure are a reminder for the user.
  def test_a_failure_of_stop_never_stops_the_turn
    assert_equal [0, "", ""], stop_raising(Interrupt)
    assert_equal [0, "", ""], stop_raising(Wt::NotConvergedError.new("another wt process holds the lock"))
    assert_equal [0, "", ""], stop_raising(Wt::InterruptedError.new("interrupted"))
    assert_equal [0, reminder("wt: 'wt sync --all' exited with 20 at the end of the turn: broken; run 'wt status'."), ""],
      stop_raising(Wt::Error.new("broken"))
    assert_equal [0, reminder("wt: the Stop hook could not synchronize the shared files: unexpected; run 'wt sync --all'."), ""],
      stop_raising(RuntimeError.new("unexpected"))
  end

  private

  def limit(lines) = Wt::ClaudeHook.send(:limit, lines)

  def reminder(text) = "#{JSON.generate("systemMessage" => text)}\n"

  # `wt hook stop` from a session in a temporary directory, with StopHook#run raising +error+.
  # Returns [exit status, stdout, stderr].
  def stop_raising(error)
    Thread.current[:wt_stop_error] = error
    stdout = StringIO.new
    stderr = StringIO.new
    input = JSON.generate({"session_id" => "s", "cwd" => Dir.tmpdir, "hook_event_name" => "Stop"})
    code = Wt::ClaudeHook.main(["stop"], stdin: StringIO.new(input), stdout:, stderr:, env: {})
    [code, stdout.string, stderr.string]
  ensure
    Thread.current[:wt_stop_error] = nil
  end
end
