# frozen_string_literal: true

require "test_helper"
require "json"
require "rbconfig"
require "tmpdir"

# The folder of one run of Unison with the merge helper, pairs/<id>/merge-<hex>/ (ICH-740;
# WT_PLAN.md, section 5): its records, and its removal once no helper holds its lock.
class MergeRunTest < Minitest::Test
  # Records whether another descriptor could take the shared flock of the run while FileUtils
  # removed it: Thread.current[:wt_test_removed_under] names the lock to try.
  module RemovalProbe
    def rm_r(list, **)
      lock = Thread.current[:wt_test_removed_under]
      if lock
        Thread.current[:wt_test_shared_free] = File.open(lock) { it.flock(File::LOCK_SH | File::LOCK_NB) }
        Thread.current[:wt_test_removed_under] = nil
      end
      super
    end
  end
  FileUtils.singleton_class.prepend(RemovalProbe)

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-merge-run"))
    @pairs = File.join(@dir, "pairs")
    @pair = File.join(@pairs, "0123456789abcdef")
    FileUtils.mkdir_p(@pair)
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # A record as the helper leaves it, with the copies it names.
  def write_record(run, name, data, files = {})
    folder = File.join(run.dir, name)
    Dir.mkdir(folder)
    files.each { |file, content| File.write(File.join(folder, file), content) }
    File.write(File.join(folder, Wt::MergeRun::RECORD), data.is_a?(String) ? data : JSON.generate(data))
    folder
  end

  def record_data(path, kind: "merge conflict", base: false, candidate: false)
    {"version" => 1, "path" => Wt::Pairs.encode(path), "kind" => kind, "hub" => "h", "worktree" => "w",
     "base" => base, "candidate" => candidate}
  end

  def lock(run) = File.join(run.dir, Wt::MergeRun::LOCK)

  def test_open_creates_a_private_run_with_its_lock
    run = Wt::MergeRun.open(@pair)

    assert_match(/\A#{Regexp.escape(@pair)}\/merge-\h{16}\z/o, run.dir)
    assert_equal 0o700, File.stat(run.dir).mode & 0o777
    assert_equal [0o600, 0], [File.stat(lock(run)).mode & 0o777, File.size(lock(run))]
    refute_equal run.dir, Wt::MergeRun.open(@pair).dir
  end

  def test_open_in_a_missing_pair_is_an_error
    error = assert_raises(Wt::Error) { Wt::MergeRun.open(File.join(@dir, "gone")) }

    assert_includes error.message, "cannot prepare the merge of the pair in #{File.join(@dir, "gone")}: "
  end

  def test_records_are_read_by_path_as_bytes
    run = Wt::MergeRun.open(@pair)
    conflict = write_record(run, "0123456789abcdef", record_data("memory/caf\xE9.md".b, base: true, candidate: true),
      "base" => "base\n", "candidate" => "candidate\n")
    write_record(run, "fedcba9876543210", record_data("memory/b.md", kind: Wt::MergeRun::MERGED))
    records = run.records

    assert_equal ["memory/caf\xE9.md".b, "memory/b.md"].sort, records.keys.sort
    found = records.fetch("memory/caf\xE9.md".b)

    assert_equal ["merge conflict", "h", "w", File.join(conflict, "base"), File.join(conflict, "candidate")],
      found.to_h.values_at(:kind, :hub, :worktree, :base, :candidate)
    assert_predicate found, :conflict?
    refute_predicate records.fetch("memory/b.md"), :conflict?
    assert_nil records.fetch("memory/b.md").base
  end

  # A record that is not whole or not valid leaves its path an error of transfer (section 3).
  def test_records_leave_out_the_ones_that_are_not_whole_or_not_valid
    run = Wt::MergeRun.open(@pair)
    write_record(run, ".new-0123456789abcdef", record_data("memory/building.md"))
    write_record(run, ".work-0123456789abcdef", record_data("memory/work.md"))
    write_record(run, "0123456789abcdeg", record_data("memory/name.md"))
    write_record(run, "0000000000000001", "{not json")
    write_record(run, "0000000000000002", "[1]")
    write_record(run, "0000000000000003", record_data("memory/v2.md").merge("version" => 2))
    write_record(run, "0000000000000004", record_data("memory/kind.md").merge("kind" => nil))
    write_record(run, "0000000000000005", record_data("memory/path.md").merge("path" => "not base64!"))
    Dir.mkdir(File.join(run.dir, "0000000000000006"))
    File.write(File.join(run.dir, "0000000000000007"), "a file")

    assert_empty run.records
  end

  def test_records_of_a_removed_run_are_an_error
    run = Wt::MergeRun.open(@pair)
    FileUtils.rm_rf(run.dir)

    error = assert_raises(Wt::Error) { run.records }

    assert_includes error.message, "cannot read the records of the merge helper in #{run.dir}"
  end

  def test_close_removes_the_run_with_its_records
    run = Wt::MergeRun.open(@pair)
    write_record(run, "0123456789abcdef", record_data("memory/a.md"), "candidate" => "x\n")
    run.close(timeout: 0)

    refute_path_exists run.dir
  end

  # A wt killed while it created the run, before any helper.
  def test_close_removes_a_run_without_its_lock
    run = Wt::MergeRun.open(@pair)
    File.delete(lock(run))
    run.close(timeout: 0)

    refute_path_exists run.dir
  end

  # A helper in a child process holds the shared flock for 0.2 seconds, then ends.
  def test_close_waits_for_the_helper_that_holds_the_lock
    run = Wt::MergeRun.open(@pair)
    script = 'File.open(ARGV[0]) { it.flock(File::LOCK_SH); puts "held"; $stdout.flush; sleep 0.2 }'
    IO.popen([RbConfig.ruby, "-e", script, lock(run)]) do |helper|
      assert_equal "held\n", helper.gets
      started = monotonic
      run.close(timeout: 5)

      assert_operator monotonic - started, :>=, 0.1
    end

    refute_path_exists run.dir
  end

  def test_close_gives_up_after_the_timeout_and_keeps_the_run
    run = Wt::MergeRun.open(@pair)
    File.open(lock(run)) do |helper|
      assert helper.flock(File::LOCK_SH | File::LOCK_NB)
      started = monotonic
      error = assert_raises(Wt::Error) { run.close(timeout: 0.2) }

      assert_operator monotonic - started, :>=, 0.2
      assert_equal 20, error.exit_code
      assert_equal "a merge helper of an interrupted run is still running in #{run.dir} (waited 0.2 seconds); " \
                   "nothing was synchronized", error.message
    end

    assert_path_exists lock(run)
    run.close(timeout: 0)

    refute_path_exists run.dir
  end

  # A lock that wt cannot open says nothing about the helpers: the run stays.
  def test_close_of_a_run_whose_lock_cannot_be_opened_is_an_error
    run = Wt::MergeRun.open(@pair)
    File.chmod(0o000, lock(run))

    error = assert_raises(Wt::Error) { run.close(timeout: 0) }

    assert_includes error.message, "cannot remove #{run.dir}: Permission denied"
    assert_path_exists lock(run)
  end

  def test_settle_removes_the_runs_of_every_pair_and_nothing_else
    runs = [Wt::MergeRun.open(@pair), Wt::MergeRun.open(FileUtils.mkdir_p(File.join(@pairs, "fedcba9876543210")).first)]
    File.write(File.join(@pairs, "not-a-pair"), "")
    File.write(File.join(@pair, "unison.log"), "")
    Dir.mkdir(File.join(@pair, "backup"))
    Wt::MergeRun.settle(@pairs, timeout: 0)

    runs.each { refute_path_exists it.dir }
    assert_equal %w[backup unison.log], Dir.children(@pair).sort
    assert_path_exists File.join(@pairs, "not-a-pair")
  end

  def test_settle_without_pairs_does_nothing
    Wt::MergeRun.settle(File.join(@dir, "missing"), timeout: 0)

    assert_equal ["pairs"], Dir.children(@dir)
  end

  def test_settle_stops_on_a_helper_that_still_runs
    run = Wt::MergeRun.open(@pair)
    File.open(lock(run)) do |helper|
      assert helper.flock(File::LOCK_SH | File::LOCK_NB)

      assert_raises(Wt::Error) { Wt::MergeRun.settle(@pairs, timeout: 0) }
    end

    assert_path_exists run.dir
  end

  # The command reports an unreadable pairs/ or pair where it reads them, for that pair alone: settle
  # skips them, and no helper could open a lock there either.
  def test_settle_skips_what_it_cannot_read
    unreadable = Wt::MergeRun.open(@pair)
    File.chmod(0o000, lock(unreadable))
    other = File.join(@pairs, "fedcba9876543210")
    Dir.mkdir(other)
    File.chmod(0o000, other)
    Wt::MergeRun.settle(@pairs, timeout: 0)

    assert_path_exists unreadable.dir
    File.chmod(0o000, @pairs)
    Wt::MergeRun.settle(@pairs, timeout: 0)
  end

  # A stale run that wt cannot remove harms nobody: no run reads the records of another.
  def test_settle_leaves_a_run_that_it_cannot_remove
    run = Wt::MergeRun.open(@pair)
    Dir.mkdir(File.join(run.dir, "0123456789abcdef"))
    File.chmod(0o500, run.dir)
    Wt::MergeRun.settle(@pairs, timeout: 0)

    assert_path_exists run.dir
  end

  # rm_rf would leave the run without a word.
  def test_close_of_a_run_that_cannot_be_removed_is_an_error
    run = Wt::MergeRun.open(@pair)
    Dir.mkdir(File.join(run.dir, "0123456789abcdef"))
    File.chmod(0o500, run.dir)

    error = assert_raises(Wt::Error) { run.close(timeout: 0) }

    assert_includes error.message, "cannot remove #{run.dir}: Permission denied"
    assert_path_exists run.dir
  end

  # A helper that takes its shared flock between the wait and the removal would merge in a run that
  # is gone: wt removes the run while it holds the exclusive flock.
  def test_close_removes_the_run_under_the_exclusive_lock
    run = Wt::MergeRun.open(@pair)
    Thread.current[:wt_test_removed_under] = lock(run)
    run.close(timeout: 0)

    refute_path_exists run.dir
    refute Thread.current[:wt_test_shared_free], "a helper could take the shared flock while wt removed the run"
  ensure
    Thread.current[:wt_test_removed_under] = Thread.current[:wt_test_shared_free] = nil
  end
end
