# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"

class CLITest < Minitest::Test
  def wt(*argv)
    stdout = StringIO.new
    stderr = StringIO.new
    code = Wt::CLI.run(argv, stdout:, stderr:)
    [code, stdout.string, stderr.string]
  end

  def assert_usage_error(argv, message)
    code, out, err = wt(*argv)

    assert_equal 64, code
    assert_equal "", out
    assert_includes err, "wt: #{message}\n"
    assert_includes err, "Run 'wt help' for more information."
  end

  def test_version_prints_the_gem_version
    assert_equal [0, "wt #{Wt::VERSION}\n", ""], wt("version")
  end

  def test_version_json_prints_a_json_object_with_the_version
    code, out, err = wt("version", "--json")

    assert_equal 0, code
    assert_equal({"version" => Wt::VERSION}, JSON.parse(out))
    assert_equal "", err
  end

  def test_help_and_help_option_list_the_public_commands
    [%w[help], %w[--help], %w[-h]].each do |argv|
      code, out, err = wt(*argv)

      assert_equal 0, code, argv.inspect
      assert_equal "", err
      assert_match(/^  init +Set up wt/, out)
      assert_match(/^  doctor \[--json\] +Check the dependencies/, out)
      assert_match(/^  help \[command\] +Show help/, out)
      assert_match(/^  version \[--json\] +Show the version/, out)
      refute_match(/merge-helper|\bhook\b/, out)
    end
  end

  def test_help_for_a_command_shows_its_usage_and_options
    code, out, err = wt("help", "version")

    assert_equal 0, code
    assert_equal "", err
    assert_includes out, "Usage: wt version [--json]"
    assert_includes out, "--json"
    assert_equal [0, out, ""], wt("version", "--help")
  end

  def test_help_for_init_and_doctor_shows_their_usage
    assert_includes wt("help", "init")[1], "Usage: wt init\n"
    assert_includes wt("help", "doctor")[1], "Usage: wt doctor [--json]\n"
    assert_includes wt("doctor", "--help")[1], "--json"
  end

  # The simulation compares one pair at a time: the help of both commands says where a conflict
  # between two linked worktrees shows (decision of the user of 2026-12-13).
  def test_help_for_status_and_sync_shows_the_options_and_the_limit_of_the_simulation
    code, out, err = wt("help", "status")

    assert_equal [0, ""], [code, err]
    assert_includes out, "Usage: wt status [--worktree <path>] [--json] [--quiet]\n"
    %w[--worktree --json --quiet].each { assert_includes out, it }
    assert_match(/^  status \[--worktree <path>\] \[--json\] \[--quiet\] +Show the last results/, wt("help")[1])
    [out, wt("help", "sync")[1]].each do |help|
      assert_includes help, "linked worktrees that changed the same file show two pending updates, and the conflict\n" \
                            "between them shows only in 'wt sync --all'.\n"
    end
  end

  # ICH-742: one file and at most one action, checked before wt reads a repository (criterion 13).
  def test_resolve_takes_one_file_and_one_action
    assert_usage_error %w[resolve], "missing <file>"
    assert_usage_error %w[resolve a.md b.md], "unexpected argument 'b.md'"
    assert_usage_error %w[resolve a.md --root --local], "--root and --local cannot be used together"
    assert_usage_error %w[resolve a.md --manual --apply m.md --root], "--manual and --apply and --root cannot be used together"
    assert_usage_error %w[resolve a.md --apply], "missing argument: --apply"
    assert_usage_error %w[resolve a.md --worktree], "missing argument: --worktree"
    %w[--all --quiet --dry-run --merge --abort].each { assert_usage_error ["resolve", "a.md", it], "invalid option: #{it}" }
    usage = "Usage: wt resolve <file> [--worktree <path>] [--manual | --apply <merged-file> | --root | --local] [--json]"

    assert_includes wt("resolve").last, usage
    assert_includes wt("help", "resolve")[1], "#{usage}\n"
    # The two conditions of Resolve#merged_target: the markers of the hub and of the worktree only,
    # and the syntax check only when every version present is valid and the file is not empty.
    assert_includes wt("help", "resolve")[1],
      "--apply refuses a conflict marker that neither the hub nor the worktree version had, and invalid\n" \
      "JSON or YAML when every version present is valid and the file is not empty. --root and --local\n"
  end

  # ICH-781: the usage errors come before wt reads or writes a settings file.
  def test_hooks_takes_the_subcommand_install_and_shows_its_limits
    assert_match(/^  hooks install \[--local\] +Write the hooks of Claude Code that run wt$/, wt("help")[1])
    assert_usage_error %w[hooks], "missing subcommand 'install'"
    assert_usage_error %w[hooks --local], "missing subcommand 'install'"
    assert_usage_error %w[hooks foo], "unknown subcommand 'foo'"
    assert_usage_error %w[hooks install extra], "unexpected argument 'extra'"
    assert_usage_error %w[hooks install --json], "invalid option: --json"
    assert_includes wt("hooks").last, "Usage: wt hooks install [--local]"

    code, out, err = wt("help", "hooks")

    assert_equal [0, ""], [code, err]
    assert_includes out, "Usage: wt hooks install [--local]\n"
    assert_includes out, "--local"
    # The line of info/exclude only when Git neither tracks nor ignores the file (ClaudeSettings.exclude).
    assert_includes out, ".claude/settings.local.json of the main worktree, which it adds to .git/info/exclude when Git\n"
    assert_includes out, "neither tracks nor ignores it. It keeps every other setting and hook, and leaves the settings\n"
    # The settings file stays as it is, but --local may still add its line of info/exclude.
    assert_includes out, "file as it is when the hooks are already there; with --local it still adds that line when it\n"
    assert_includes out, "Known limits: a session started in a linked worktree may not read the file of --local; nothing\n"
    assert_includes out, "stops it once for each session and each new conflict of the worktree of the session (of every\n"
    assert_equal [0, out, ""], wt("hooks", "--help")
  end

  def test_missing_command_prints_the_usage_on_stderr
    assert_usage_error [], "missing command"
    assert_includes wt.last, "Usage: wt <command> [options]"
  end

  def test_unknown_command_is_a_usage_error
    assert_usage_error %w[bogus], "unknown command 'bogus'"
    # merge-helper is an internal command: without its path it prints only its own usage.
    assert_equal [64, "", "wt: usage: wt merge-helper <path>\n"], wt("merge-helper")
  end

  def test_unknown_option_is_a_usage_error
    assert_usage_error %w[version --bogus], "invalid option: --bogus"
    assert_includes wt("version", "--bogus").last, "Usage: wt version [--json]"
    assert_usage_error %w[--bogus], "invalid option: --bogus"
    assert_usage_error %w[help --json], "invalid option: --json"
  end

  def test_abbreviated_options_are_rejected
    assert_usage_error %w[version -j], "invalid option: -j"
    assert_usage_error %w[version --js], "invalid option: --js"
    assert_usage_error %w[version -json], "invalid option: -json"
    assert_usage_error %w[--he], "invalid option: --he"
  end

  def test_option_parser_builtin_switches_do_not_exit
    assert_usage_error %w[--version], "invalid option: --version"
    assert_usage_error %w[version --version], "invalid option: --version"
  end

  def test_arguments_with_invalid_utf8_bytes_are_a_usage_error
    {["\xff"] => "unknown command", ["--\xff"] => "invalid option",
     ["version", "\xff"] => "unexpected argument", ["help", "\xff"] => "unknown command"}.each do |argv, message|
      code, out, err = wt(*argv)

      assert_equal 64, code, argv.inspect
      assert_equal "", out
      assert err.b.start_with?("wt: #{message}"), err.inspect
    end
  end

  # Like a buffered stdout on a full disk: writes succeed, the flush fails.
  class FullDiskStdout < StringIO
    def flush = raise(Errno::ENOSPC)
  end

  # Like an unwritable stderr, which is unbuffered: the write itself fails.
  class BrokenStderr
    def puts(*) = raise(Errno::EPIPE)
  end

  def test_stdout_write_error_exits_with_20
    stderr = StringIO.new

    assert_equal 20, Wt::CLI.run(%w[version], stdout: FullDiskStdout.new, stderr:)
    assert_match(/\Awt: cannot write to stdout: No space left on device/, stderr.string)
    assert_equal 20, Wt::CLI.run(%w[help], stdout: FullDiskStdout.new, stderr: StringIO.new)
  end

  def test_stderr_write_error_keeps_the_exit_code_of_the_error
    assert_equal 64, Wt::CLI.run(%w[bogus], stdout: StringIO.new, stderr: BrokenStderr.new)
  end

  # Like Ctrl-C while a command runs: Ruby raises Interrupt in the main thread.
  class InterruptedStdout < StringIO
    def puts(*) = raise(Interrupt)
  end

  def test_interrupt_prints_one_line_instead_of_a_backtrace_and_exits_with_130
    stderr = StringIO.new

    assert_equal 130, Wt::CLI.run(%w[version], stdout: InterruptedStdout.new, stderr:)
    assert_equal "wt: interrupted\n", stderr.string
  end

  def test_extra_arguments_are_a_usage_error
    assert_usage_error %w[version extra], "unexpected argument 'extra'"
    assert_usage_error %w[init extra], "unexpected argument 'extra'"
    assert_usage_error %w[init --json], "invalid option: --json"
    assert_usage_error %w[doctor extra], "unexpected argument 'extra'"
    assert_usage_error %w[help nope], "unknown command 'nope'"
    assert_usage_error %w[help version extra], "too many arguments"
  end
end
