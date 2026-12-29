# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# A signal to wt alone while Unison runs, as from the timeout of a hook (ICH-843; WT_PLAN.md, section 14,
# E25): wt waits for the end of Unison, saves the state of the pair, then stops once.
class SignalsTest < Minitest::Test
  include GitSandbox
  include WtCommand

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    write_file(@main, "memory/a.md", "a\n")
    assert_equal 0, wt("sync", "--all", dir: @main).first
    write_file(@main, "memory/b.md", "b\n")
  end

  # A PATH whose unison says when it starts, waits, runs the real one and says when it ends.
  def slow_unison
    @ready, @ended = %w[ready ended].map { File.join(sandbox, it) }
    bin = File.join(sandbox, "bin")
    Dir.mkdir(bin)
    File.write(File.join(bin, "unison"), <<~SH, perm: 0o755)
      #!/bin/sh
      touch '#{@ready}'
      sleep 0.6
      '#{find_program("unison")}' "$@"
      code=$?
      touch '#{@ended}'
      exit $code
    SH
    "#{bin}:#{clean_env.fetch("PATH")}"
  end

  # Runs `wt sync` after the shell line +before+ and sends it +signals+ while Unison runs. Returns the
  # Process::Status and stderr.
  def interrupted_sync(*signals, before: ":")
    err = File.join(sandbox, "err")
    pid = Process.spawn(clean_env.merge("PATH" => slow_unison), "/bin/sh", "-c", "#{before}; exec \"$@\"", "sh", *wt_command("sync"),
      chdir: @tree, unsetenv_others: true, out: File::NULL, err:, rlimit_core: 0)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    sleep 0.01 until File.exist?(@ready) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    signals.each do |signal|
      Process.kill(signal, pid)
      sleep 0.1
    end
    [Process.wait2(pid).last, File.read(err)]
  end

  # Unison ended and copied the file, and the pair needs no recovery.
  def assert_pair_ready
    assert_path_exists @ended if @ended
    assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
    code, _, err = wt("sync", dir: @tree)

    assert_equal [0, ""], [code, err]
  end

  [%w[INT], %w[INT INT]].each do |signals|
    define_method(:"test_#{signals.join("_").downcase}_waits_for_unison_and_exits_with_130_once") do
      status, err = interrupted_sync(*signals)

      assert_equal [130, "wt: interrupted\n"], [status.exitstatus, err]
      assert_pair_ready
    end
  end

  # The first signal ends wt, as if it had not waited: the caller sees which one it was.
  [%w[TERM], %w[HUP], %w[QUIT], %w[USR1], %w[HUP INT], %w[TERM HUP]].each do |signals|
    define_method(:"test_#{signals.join("_").downcase}_waits_for_unison_and_ends_wt") do
      status, err = interrupted_sync(*signals)

      assert_equal [Signal.list.fetch(signals.first), ""], [status.termsig, err]
      assert_pair_ready
    end
  end

  # A signal while wt saves the fingerprint of the pair, after Unison ended.
  {"INT" => [130, "wt: interrupted\n"], "TERM" => [nil, ""]}.each do |signal, ending|
    define_method(:"test_a_sig#{signal.downcase}_while_wt_saves_the_fingerprint_leaves_the_pair_ready") do
      code, _, err = wt_at({at: "pairs.write_file pairs.json", kill: signal}, "sync", dir: @tree)

      assert_equal ending, [code, err]
      assert_pair_ready
    end
  end

  # As nohup starts it.
  def test_an_ignored_hup_does_not_stop_wt
    status, err = interrupted_sync("HUP", "HUP", before: "trap '' HUP")

    assert_equal [0, ""], [status.exitstatus, err]
    assert_pair_ready
  end
end
