# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class RunnerTest < Minitest::Test
  def setup
    @runner = Wt::Runner.new
  end

  def test_run_returns_stdout_stderr_and_the_exit_status
    result = @runner.run("sh", "-c", "echo out; echo err >&2; exit 3")

    assert_equal "out\n", result.stdout
    assert_equal "err\n", result.stderr
    assert_equal 3, result.status
    refute_predicate result, :success?
  end

  def test_exit_status_zero_is_a_success
    result = @runner.run("true")

    assert_equal ["", "", 0], [result.stdout, result.stderr, result.status]
    assert_predicate result, :success?
  end

  def test_arguments_reach_the_program_unchanged
    result = @runner.run("printf", "%s\n", "two words", "$HOME", ";", "`id`", "*", "")

    assert_equal "two words\n$HOME\n;\n`id`\n*\n\n", result.stdout
  end

  # Open3.capture3("echo hello") would split the string into words, and with a ";" it would start a shell.
  def test_a_lone_string_is_a_program_name_not_a_command_line
    ["echo hello", "echo hello; true"].each do |command|
      error = assert_raises(Wt::Error) { @runner.run(command) }

      assert_equal "#{command}: command not found", error.message
    end
  end

  def test_missing_program_raises_an_error_with_exit_code_20
    error = assert_raises(Wt::Error) { @runner.run("wt-no-such-program", "argument") }

    assert_equal "wt-no-such-program: command not found", error.message
    assert_equal 20, error.exit_code
  end

  def test_a_program_that_cannot_start
    Dir.mktmpdir("wt-runner") do |dir|
      program = File.join(dir, "program").tap { File.write(it, "") }
      error = assert_raises(Wt::Error) { @runner.run(program) { it.write("input") } }

      assert_equal "cannot run #{program}: Permission denied - #{program}", error.message
    end
  end

  def test_chdir_sets_the_working_directory_of_the_program
    Dir.mktmpdir("wt-runner") do |dir|
      assert_equal "#{File.realpath(dir)}\n", @runner.run("pwd", chdir: dir).stdout
    end
  end

  def test_missing_working_directory_is_not_reported_as_a_missing_program
    error = assert_raises(Wt::Error) { @runner.run("pwd", chdir: "/wt-no-such-directory") }

    assert_equal "/wt-no-such-directory: no such directory", error.message
  end

  def test_env_reaches_the_program_and_leaves_the_environment_of_the_process_alone
    result = @runner.run("sh", "-c", 'printf %s "$WT_RUNNER_TEST"', env: {"WT_RUNNER_TEST" => "a b"})

    assert_equal "a b", result.stdout
    assert_nil ENV.fetch("WT_RUNNER_TEST", nil)
  end

  # More than a pipe holds, in both directions at once, as bytes.
  def test_input_reaches_the_program_as_it_is
    input = "\xFF\r\n\0".b * 100_000

    assert_equal input, @runner.run("cat") { it.write(input) }.stdout.b
    assert_equal "", @runner.run("cat").stdout
  end

  # A program that does not read its input: its status and its stderr, and not a broken pipe.
  def test_a_program_that_stops_before_the_end_of_the_input
    result = @runner.run("sh", "-c", "echo no >&2; exit 3") { it.write("x" * 1_000_000) }

    assert_equal ["no\n", 3], [result.stderr, result.status]
  end

  # An error of the block that writes the input comes out alone, after the end of the program, and as it
  # is: the program ran, and a file that the block does not find is not a missing program.
  def test_an_error_while_the_input_is_written
    out, err = capture_subprocess_io do
      [ArgumentError, Errno::ENOSPC, Errno::ENOENT].each do |error|
        raised = assert_raises(error) { @runner.run("cat", chdir: "/") { raise error, "no" } }

        assert_equal error.new("no").message, raised.message
      end
    end

    assert_equal ["", ""], [out, err]
  end

  # The user pressed Ctrl-C while the input was written: an error of the block does not hide it.
  def test_a_signal_comes_out_before_an_error_of_the_input
    assert_raises(Interrupt) do
      @runner.run("cat") do
        Process.kill(:INT, Process.pid)
        raise Errno::ENOSPC
      end
    end
  end

  def test_a_program_killed_by_a_signal_has_no_exit_status
    result = @runner.run("sh", "-c", "kill -KILL $$")

    assert_nil result.status
    refute_predicate result, :success?
  end

  # A process that runs a slow program with Runner#run, and prints the exception that the signals
  # raised and whether the program reached its end.
  SIGNAL_DRIVER = <<~'RUBY'
    require "wt"
    ready, done = ARGV
    begin
      Wt::Runner.new.run("sh", "-c", 'touch "$1"; sleep 0.6; touch "$2"', "sh", ready, done)
      puts "returned"
    rescue SignalException => e
      puts "#{e.class} #{e.signo} ended=#{File.exist?(done)}"
    end
  RUBY

  # Only wt receives these signals, as from the timeout of a hook: the program goes on, and wt
  # waits for it, then raises the first signal once, without the backtrace of the reading threads.
  {%w[INT INT] => "Interrupt 2", %w[TERM] => "SignalException 15", %w[HUP INT] => "SignalException 1", %w[QUIT] => "SignalException 3",
   %w[USR1 USR2] => "SignalException 10", %w[ALRM] => "SignalException 14"}.each do |signals, raised|
    define_method(:"test_#{signals.join("_").downcase}_wait_for_the_program_and_raise_once") do
      Dir.mktmpdir("wt-runner") do |dir|
        ready, done, err = %w[ready done err].map { File.join(dir, it) }
        lib = File.expand_path("../../lib", __dir__)
        pid = Process.spawn(RbConfig.ruby, "-I", lib, "-e", SIGNAL_DRIVER, ready, done, out: File.join(dir, "out"), err:)
        sleep 0.01 until File.exist?(ready)
        signals.each do
          Process.kill(it, pid)
          sleep 0.1
        end
        Process.wait(pid)

        assert_equal ["#{raised} ended=true\n", ""], [File.read(File.join(dir, "out")), File.read(err)]
      end
    end
  end

  # A runner that sends itself +signal+ as soon as it calls trap for +name+: with a block when it takes
  # the signals, without one when it gives them back.
  def runner_signalled(signal, at:, taking:)
    Class.new(Wt::Runner) do
      define_singleton_method(:trap) do |name, *handler, &block|
        super(name, *handler, &block).tap { Process.kill(signal, Process.pid) if name == at && taking == !block.nil? }
      end
    end
  end

  def with_handler(name, handler)
    previous = trap(name, handler)
    yield
  ensure
    trap(name, previous)
  end

  # nohup starts wt with HUP ignored: also the one that comes before wt knows it is ignored.
  def test_an_ignored_signal_stays_ignored
    with_handler("HUP", "IGNORE") do
      runner = runner_signalled("HUP", at: "HUP", taking: true)
      inside = runner.holding_signals do
        Process.kill("HUP", Process.pid)
        # The programs that wt runs ignore it too.
        @runner.run("sh", "-c", "kill -HUP $$; echo alive").stdout
      end

      assert_equal ["alive\n", "IGNORE"], [inside, trap("HUP", "IGNORE")]
    end
  end

  # A Ctrl-C at any point of the end of the block: the caller that rescues it finds every handler back,
  # and the next block holds the signals again.
  def test_a_signal_while_the_handlers_go_back_leaves_none_behind
    names = Wt::Runner::SIGNALS
    before = names.to_h { |name| [name, trap(name, "DEFAULT")] }
    names.each do |at|
      assert_raises(Interrupt, at) { runner_signalled("INT", at:, taking: false).holding_signals { nil } }
      assert_equal ["DEFAULT"] * names.size, names.map { trap(it, "DEFAULT") }, at
      refute Thread.current[:wt_holding_signals], at
    end
  ensure
    before&.each { |name, handler| trap(name, handler) }
  end
end
