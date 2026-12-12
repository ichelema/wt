# frozen_string_literal: true

require "test_helper"
require "rbconfig"
require "tmpdir"

class LockTest < Minitest::Test
  LIB = File.expand_path("../../lib", __dir__)

  # Holds the lock, reports "locked", optionally starts a child process, then sleeps.
  HOLDER = <<~'RUBY'
    require "wt/errors"
    require "wt/lock"
    Wt::Lock.hold(ARGV[0], timeout: 5) do
      child = spawn("sleep", "60") if ARGV[2] == "with-child"
      puts "locked #{child}"
      $stdout.flush
      sleep ARGV[1].to_f
    end
  RUBY

  def setup
    @dir = Dir.mktmpdir("wt-lock")
    @path = File.join(@dir, "sync.lock")
    @pids = []
  end

  def teardown
    @pids.each do |pid|
      Process.kill("KILL", pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
      # already gone, or not a direct child of the test process
    end
    FileUtils.remove_entry(@dir)
  end

  def test_hold_runs_the_block_and_returns_its_value
    assert_equal :done, Wt::Lock.hold(@path, timeout: 1) { :done }
    assert_equal 0o600, File.stat(@path).mode & 0o777
  end

  def test_a_held_lock_times_out_with_exit_code_11
    started = monotonic
    error = Wt::Lock.hold(@path, timeout: 1) do
      assert_raises(Wt::NotConvergedError) { Wt::Lock.hold(@path, timeout: 0.2) { flunk "lock acquired twice" } }
    end

    assert_equal 11, error.exit_code
    assert_includes error.message, @path
    assert_operator monotonic - started, :>=, 0.2
  end

  def test_timeout_zero_does_not_wait
    Wt::Lock.hold(@path, timeout: 1) do
      started = monotonic
      assert_raises(Wt::NotConvergedError) { Wt::Lock.hold(@path, timeout: 0) { flunk "lock acquired twice" } }
      assert_operator monotonic - started, :<, Wt::Lock::POLL_SECONDS
    end
  end

  def test_the_lock_is_released_after_an_error_in_the_block
    assert_raises(RuntimeError) { Wt::Lock.hold(@path, timeout: 1) { raise "boom" } }

    assert_equal :free, Wt::Lock.hold(@path, timeout: 0) { :free }
  end

  def test_a_second_process_waits_until_the_first_one_releases_the_lock
    start_holder(0.4)

    started = monotonic
    assert_equal :mine, Wt::Lock.hold(@path, timeout: 5) { :mine }
    assert_operator monotonic - started, :>=, 0.2
  end

  def test_a_second_process_times_out_while_the_first_one_holds_the_lock
    start_holder(60)

    assert_raises(Wt::NotConvergedError) { Wt::Lock.hold(@path, timeout: 0.2) { flunk "lock acquired twice" } }
  end

  def test_the_lock_is_released_when_the_holder_receives_a_signal
    %w[TERM KILL].each do |signal|
      pid, = start_holder(60)
      Process.kill(signal, pid)
      Process.wait(pid)

      assert_equal signal, Wt::Lock.hold(@path, timeout: 0) { signal }
    end
  end

  def test_a_child_process_of_the_holder_does_not_keep_the_lock
    pid, child = start_holder(60, "with-child")
    @pids << child
    Process.kill("KILL", pid)
    Process.wait(pid)

    assert_equal 1, Process.kill(0, child), "the child process must still be running"
    assert_equal :free, Wt::Lock.hold(@path, timeout: 0) { :free }
  end

  private

  # Starts a process that holds the lock for +seconds+ and returns [pid, pid of its child or nil].
  def start_holder(seconds, *options)
    reader, writer = IO.pipe
    pid = spawn(RbConfig.ruby, "-I", LIB, "-e", HOLDER, @path, seconds.to_s, *options, out: writer)
    writer.close
    @pids << pid
    line = reader.gets
    reader.close

    assert_match(/\Alocked/, line, "the holder process did not take the lock")
    [pid, line.split[1]&.to_i]
  end

  def monotonic
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
