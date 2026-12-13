# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "timeout"
require "tmpdir"

# bin/ptest on a project of its own: the groups, the totals, the one seed, the times, the timeout,
# the signals and the merged coverage.
class PtestTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "bin", "ptest")

  def setup
    @dir = File.realpath(Dir.mktmpdir("ptest-test"))
    FileUtils.mkdir_p(File.join(@dir, "tmp"))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_the_groups_follow_the_times_and_the_total_sums_the_processes
    %w[a b c d].each { probe_test(it) }
    write("test/support/test_times.tsv", "3.0\ttest/a_test.rb\n2.0\ttest/b_test.rb\n1.0\ttest/c_test.rb\n")
    out, err, status = run_ptest("-j", "2")

    assert_equal [0, ""], [status.exitstatus, err]
    # LPT: a (3) in the first, b (2) in the second, c (1) in the second (2 < 3), d (1, without a time) in the first (3 = 3)
    assert_equal seen("a").first, seen("d").first
    assert_equal seen("b").first, seen("c").first
    refute_equal seen("a").first, seen("b").first
    assert_includes out, "files without a time in test/support/test_times.tsv (they count 1.0 s): test/d_test.rb"
    assert_includes out, "== process 1/2: 2 files, estimate 4 s"
    assert_includes out, "== process 2/2: 2 files, estimate 3 s"
    assert_equal "4 runs, 4 assertions, 0 failures, 0 errors, 0 skips\n", total(out)
  end

  def test_a_failing_test_exits_with_1_and_prints_the_command_that_repeats_its_process
    probe_test("a")
    probe_test("b", "assert_equal 1, 2")
    out, _, status = run_ptest("-j", "2", "--seed", "7")

    assert_equal 1, status.exitstatus
    assert_match(/^ptest: repeat process \d: bundle exec ruby .*b_test\.rb.* -- --seed 7$/, out)
    assert_equal "2 runs, 2 assertions, 1 failures, 0 errors, 0 skips\n", total(out)
  end

  def test_all_the_processes_use_one_seed_and_seed_repeats_it
    %w[a b c].each { probe_test(it) }
    out, _, status = run_ptest("-j", "3")
    seed = out[/^ptest: 3 processes, 3 files, seed (\d+)$/, 1]

    assert_equal 0, status.exitstatus
    refute_nil seed
    assert_equal [seed.to_i] * 3, %w[a b c].map { seen(it).last }
    assert_equal 3, %w[a b c].map { seen(it).first }.uniq.size

    _, _, status = run_ptest("-j", "3", "--seed", "1234")

    assert_equal 0, status.exitstatus
    assert_equal [1234] * 3, %w[a b c].map { seen(it).last }
  end

  def test_write_times_rewrites_the_times_only_after_a_green_run
    %w[a b].each { probe_test(it) }
    write("test/empty_test.rb", "")
    times = File.join(@dir, "test/support/test_times.tsv")
    _, _, status = run_ptest("-j", "2", "--write-times")
    lines = File.readlines(times, chomp: true)

    assert_equal 0, status.exitstatus
    assert_equal %w[test/a_test.rb test/b_test.rb test/empty_test.rb], lines.map { it.split("\t").last }.sort
    lines.each { assert_match(/\A\d+\.\d\d\t/, it) }

    File.write(times, "old\n")
    probe_test("c", "assert_equal 1, 2")
    _, _, status = run_ptest("-j", "2", "--write-times")

    assert_equal 1, status.exitstatus
    assert_equal "old\n", File.read(times)
  end

  def test_a_process_over_the_timeout_exits_with_137
    probe_test("a")
    probe_test("b", "sleep 60")
    out, _, status = Timeout.timeout(40) { run_ptest("-j", "2", "--timeout", "2") }

    assert_equal 137, status.exitstatus
    assert_includes out, "(timeout after 2 s)"
  end

  def test_term_stops_every_process_and_exits_with_143
    probe_test("a", "sleep 60")
    err = File.join(@dir, "tmp", "err.log")
    pid = Process.spawn(env, RbConfig.ruby, SCRIPT, "-j", "1", chdir: @dir, in: File::NULL, out: File::NULL, err:)
    Timeout.timeout(30) { sleep 0.1 until File.exist?(File.join(@dir, "tmp", "a")) }
    worker = seen("a").first
    Process.kill("TERM", pid)
    _, status = Timeout.timeout(30) { Process.wait2(pid) }

    assert_equal 143, status.exitstatus
    assert_raises(Errno::ESRCH) { Process.kill(0, worker) }
    assert_includes File.read(err), "ptest: stopped by SIGTERM"
  end

  def test_coverage_merges_the_processes_and_checks_the_thresholds_on_the_merged_result
    write("lib/fixture.rb", <<~RUBY)
      module Fixture
        def self.one
          1
        end

        def self.two
          2
        end
      end
    RUBY
    %w[coverage.rb coverage_profile.rb].each { write("test/support/#{it}", File.read(File.join(ROOT, "test/support", it))) }
    fixture = File.join(@dir, "lib/fixture.rb").dump
    header = 'require_relative "support/coverage"'
    # Each test covers half of the file: only the merged result reaches the thresholds.
    probe_test("a", "require #{fixture}; assert_equal 1, Fixture.one", header:)
    probe_test("b", "require #{fixture}; assert_equal 2, Fixture.two", header:)
    _, _, status = run_ptest("-j", "2", "--coverage")

    refute_equal seen("a").first, seen("b").first
    assert_equal 0, status.exitstatus
    assert_includes File.read(File.join(@dir, "coverage/.last_run.json")), '"line": 100.0'

    FileUtils.rm(File.join(@dir, "test/b_test.rb"))
    out, _, status = run_ptest("-j", "2", "--coverage")

    assert_equal 2, status.exitstatus
    assert_match(/Line coverage \([\d.]+%\) is below the expected minimum coverage \(98\.00%\)/, out)
  end

  def test_the_c_locale_and_bytes_that_are_not_utf8_give_the_same_total
    probe_test("a", '$stdout.write("\xFF\xFE à\n".b)')
    out, _, status = run_ptest("-j", "1", env: {"LANG" => "C", "LC_ALL" => "C"})

    assert_equal 0, status.exitstatus
    assert_equal "1 runs, 0 assertions, 0 failures, 0 errors, 0 skips\n", total(out)
  end

  def test_a_wrong_usage_exits_with_2_and_a_message
    probe_test("a")
    [%w[-j 0], %w[--timeout x], %w[--seed -1], %w[-j]].each do |args|
      _, err, status = run_ptest(*args)

      assert_equal 2, status.exitstatus, args.join(" ")
      assert_includes err, "Usage: bin/ptest", args.join(" ")
    end
  end

  private

  def write(path, text)
    path = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # A test that writes the pid of its process and the seed of Minitest to tmp/<name>.
  def probe_test(name, body = "assert true", header: "")
    write("test/#{name}_test.rb", <<~RUBY)
      #{header}
      class #{name.capitalize}ProbeTest < Minitest::Test
        def test_#{name}
          File.write(#{File.join(@dir, "tmp", name).dump}, "\#{Process.pid} \#{Minitest.seed}")
          #{body}
        end
      end
    RUBY
  end

  def env = {"BUNDLE_GEMFILE" => ENV.fetch("BUNDLE_GEMFILE", File.join(ROOT, "Gemfile")), "LANG" => "C.UTF-8", "LC_ALL" => "C.UTF-8"}

  def run_ptest(*args, env: {})
    Open3.capture3(self.env.merge(env), RbConfig.ruby, SCRIPT, *args, chdir: @dir, stdin_data: "")
  end

  def seen(name) = File.read(File.join(@dir, "tmp", name)).split.map(&:to_i)

  def total(out) = out.lines.grep(/\A\d+ runs, /).last
end
