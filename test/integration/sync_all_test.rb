# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require "yaml"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# `wt sync --all`: every pair in passes, until the replicas converge (WT_PLAN.md, section 6), with
# real Git worktrees and the real Unison.
class SyncAllTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  ARCHIVE = /\Aar\h{32}\z/

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
    @processes = []
  end

  def teardown
    @processes.each do |process|
      Process.kill("KILL", process.pid)
    rescue Errno::ESRCH
      # already gone
    ensure
      process.join
    end
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  # Linked worktrees outside the hub, in the order of `git worktree list`.
  def trees(*names)
    created = names.map { add_worktree(@main, File.join(sandbox, it), "--detach") }
    linked & created
  end

  def linked = Wt::Repository.discover(@main).linked_worktrees.map(&:path)

  # The shared files of a replica: relative path => content, or :directory.
  def files(dir)
    entries = Dir.glob(["memory", "memory/**/*"], File::FNM_DOTMATCH, base: dir).reject { it.end_with?("/.") }
    entries.sort.to_h do |entry|
      path = File.join(dir, entry)
      [entry, File.directory?(path) ? :directory : File.read(path)]
    end
  end

  # Type, mode, time and content of the shared files of every replica: Unison changes its archives
  # also in a simulation (E11).
  def shared(*dirs) = dirs.map { snapshot(File.join(it, "memory")) }

  def marker(tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree) = File.read(marker(tree)).chomp

  def registry = JSON.parse(File.read(File.join(@state, "state", "pairs.json")))

  def results = JSON.parse(File.read(File.join(@state, "state", "results.json")))

  def configure(**settings)
    config = {"version" => 1, "paths" => Wt::Config::DEFAULT_PATHS}.merge(settings.transform_keys(&:to_s))
    File.write(File.join(@state, "config.yml"), YAML.dump(config))
  end

  # The hub and +trees+ registered and holding memory/a.md.
  def synchronized(*trees)
    write_file(@main, "memory/a.md", "a\n")
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    trees.each { assert_equal({"memory" => :directory, "memory/a.md" => "a\n"}, files(it)) }
  end

  def test_sync_in_the_hub_is_sync_all_and_all_from_a_linked_worktree_synchronizes_every_pair
    created = %w[a b].map { add_worktree(@main, File.join(@main, ".claude/worktrees", it), "--detach") }
    first, second = linked & created
    names = [first, second].map { it.delete_prefix("#{@main}/") }
    write_file(@main, "memory/a.md", "a\n")

    code, out, err = wt("sync", "--all", dir: second)

    assert_equal [0, ""], [code, err]
    assert_equal "[REGISTERED] #{names[0]}: new pair #{pair_id(first)}\n[OK] #{names[0]}: synchronization complete\n" \
                 "[REGISTERED] #{names[1]}: new pair #{pair_id(second)}\n[OK] #{names[1]}: synchronization complete\n" \
                 "All replicas hold the same files after 1 pass\n", out
    [first, second].each { assert_equal "a\n", File.read(File.join(it, "memory/a.md")) }

    expected = "[OK] #{names[0]}: synchronization complete\n[OK] #{names[1]}: synchronization complete\n" \
               "All replicas hold the same files after 1 pass\n"
    write_file(@main, "memory/a.md", "b\n")

    assert_equal [0, expected, ""], wt("sync", dir: @main)
    [first, second].each { assert_equal "b\n", File.read(File.join(it, "memory/a.md")) }
    write_file(@main, "memory/a.md", "c\n")

    assert_equal [0, expected, ""], wt("sync", "--all", dir: @main)
    [first, second].each { assert_equal "c\n", File.read(File.join(it, "memory/a.md")) }
    code, out, err = wt("sync", "--json", dir: @main)
    report = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal [true, true, 1, true], report.values_at("ok", "all", "passes", "converged")
    assert_equal [first, second], report["pairs"].map { it["worktree"] }
  end

  # T04
  def test_t04_a_change_in_a_linked_worktree_reaches_the_hub_and_the_other_worktrees
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(first, "memory/a.md", "from first\n")
    write_file(first, "memory/new.md", "new\n")

    code, out, err = wt("sync", "--all", dir: first)

    assert_equal [0, ""], [code, err]
    assert_includes out, "All replicas hold the same files after 1 pass\n"
    expected = {"memory" => :directory, "memory/a.md" => "from first\n", "memory/new.md" => "new\n"}
    [@main, first, second].each { assert_equal expected, files(it), it }
  end

  # T06
  def test_t06_identical_changes_in_two_worktrees_converge_without_a_conflict
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(first, "memory/a.md", "the same edit\n")
    write_file(second, "memory/a.md", "the same edit\n")
    assert_equal "a\n", File.read(File.join(@main, "memory/a.md"))

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    refute_includes out, "[CONFLICT]"
    assert_empty Dir.children(conflicts_dir)
    assert_equal [0, "No open conflicts\n", ""], wt("conflicts", "--all", dir: @main)
    [@main, first, second].each { assert_equal "the same edit\n", File.read(File.join(it, "memory/a.md")), it }
  end

  # T11
  def test_t11_the_last_worktree_updates_the_first_one_in_the_second_pass
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(second, "memory/a.md", "from second\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal "[OK] #{first}: synchronization complete\n[OK] #{second}: synchronization complete\n" \
                 "All replicas hold the same files after 2 passes\n", out, "the lines of the last pass"
    [@main, first, second].each { assert_equal "from second\n", File.read(File.join(it, "memory/a.md")), it }
  end

  def test_three_worktrees_with_changes_to_different_files_converge
    trees = trees("one", "two", "three")
    synchronized(*trees)
    trees.each_with_index { |tree, index| write_file(tree, "memory/#{index}.md", "#{index}\n") }
    write_file(@main, "memory/a.md", "hub\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_match(/^All replicas hold the same files after \d passes\n\z/, out)
    expected = {"memory" => :directory, "memory/0.md" => "0\n", "memory/1.md" => "1\n", "memory/2.md" => "2\n",
                "memory/a.md" => "hub\n"}
    [@main, *trees].each { assert_equal expected, files(it), it }
  end

  # A transfer that a signal stopped leaves .unison.<name>.<hash>.unison.tmp in a replica. Unison
  # never propagates these names (section 14, E32): they do not count in the comparison.
  def test_a_temporary_file_of_unison_does_not_stop_the_convergence
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(second, "memory/.unison.big.bin.0123456789abcdef0123456789abcdef.unison.tmp", "half\n")
    write_file(first, "memory/.unison.tmp", "half\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_match(/^All replicas hold the same files after 1 pass\n\z/, out)
    refute_path_exists File.join(@main, "memory/.unison.tmp")
  end

  # D14 compares a worktree without a pair with the hub as it is before any pair runs: its first
  # synchronization must see that hub, not the one that an earlier pair of the pass changed.
  def test_a_worktree_registered_by_sync_all_does_not_bring_back_a_deletion
    existing, fresh = trees("existing", "fresh")
    write_file(@main, "memory/x.md", "x\n")
    write_file(@main, "memory/k.md", "k\n")
    assert_equal 0, wt("sync", dir: existing).first
    write_file(fresh, "memory/x.md", "x\n")
    write_file(fresh, "memory/k.md", "k\n")
    write_file(existing, "memory/x.md", "x2\n")
    File.delete(File.join(existing, "memory/k.md"))

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    refute_includes out, "[CONFLICT]"
    expected = {"memory" => :directory, "memory/x.md" => "x2\n"}
    [@main, existing, fresh].each { assert_equal expected, files(it), it }
  end

  # A worktree that wt cannot read is an error of its pair alone: the other pairs of the pass go on.
  def test_an_unreadable_worktree_keeps_the_other_pairs_of_the_pass
    broken, healthy = trees("broken", "healthy")
    synchronized(broken, healthy)
    private = File.join(broken, "memory/private")
    Dir.mkdir(private)
    File.chmod(0o000, private)
    write_file(healthy, "memory/new.md", "new\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [20, "wt: synchronization failed\n"], [code, err], out
    assert_match(/^\[ERROR\] #{Regexp.escape(broken)}: cannot read .*Permission denied/, out)
    assert_includes out, "[OK] #{healthy}: synchronization complete\n"
    assert_equal "new\n", File.read(File.join(@main, "memory/new.md"))
    assert_equal "error", JSON.parse(File.read(File.join(@state, "state", "results.json")))["pairs"][pair_id(broken)]["outcome"]
  ensure
    File.chmod(0o700, private) if private && File.exist?(private)
  end

  # The same with a name that is not ASCII: the message of the system is binary text, and wt must
  # not mix it with UTF-8 (one line and 20, never a backtrace), also with --json and for one pair.
  def test_an_unreadable_entry_with_a_name_that_is_not_ascii_is_an_error_of_its_pair
    broken, healthy = trees("broken", "healthy")
    synchronized(broken, healthy)
    private = File.join(broken, "memory/privé")
    Dir.mkdir(private)
    File.chmod(0o000, private)
    write_file(healthy, "memory/new.md", "new\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [20, "wt: synchronization failed\n"], [code, err], out
    assert_match(/^\[ERROR\] #{Regexp.escape(broken)}: cannot read .*privé.*Permission denied/, out.dup.force_encoding("UTF-8"))
    assert_equal "new\n", File.read(File.join(@main, "memory/new.md"))
    code, out, err = wt("sync", "--json", dir: broken)

    assert_equal [20, ""], [code, err]
    assert_includes JSON.parse(out)["message"], "Permission denied"
  ensure
    File.chmod(0o700, private) if private && File.exist?(private)
  end

  # A file that wt cannot read, in the hub, in the worktree or in both, while a change waits: wt says so before it
  # writes, whatever command synchronizes the pair, and names the one of the hub first.
  def test_an_unreadable_file_stops_its_pair_before_any_write
    skip "root reads every file" if Process.uid.zero?
    first = trees("first").first
    synchronized(first)
    commands = {["sync", "--all"] => @main, ["sync"] => first, ["attach", first] => @main}
    {[@main] => first, [first] => @main, [@main, first] => @main}.each_with_index do |(broken, other), index|
      locked = broken.map { File.join(it, "memory/a.md") }
      mode = File.stat(locked.first).mode
      write_file(other, "memory/#{index}.md", "waits\n")
      before = shared(@main, first)
      message = "cannot read #{locked.first}: Permission denied @ rb_sysopen - #{locked.first}"
      commands.each do |command, dir|
        File.chmod(0, *locked)
        code, out, err = wt(*command, dir:)
        File.chmod(mode, *locked)

        # With --all the worktree is an error of its pair alone.
        alone = broken == [first] && command.include?("--all")
        expected = alone ? ["[ERROR] #{first}: #{message}\n", "wt: synchronization failed\n"] : ["", "wt: #{message}\n"]

        assert_equal [20, *expected], [code, out, err]
        assert_equal before, shared(@main, first), command.inspect
      end
      assert_equal 0, wt("sync", "--all", dir: @main).first
      [@main, first].each { assert_path_exists File.join(it, "memory/#{index}.md") }
    end
  end

  # A pair registered and then stopped before its first run (a Ctrl-C of --all) has no base yet:
  # its next run is still a union, so it gets the check of D14 and runs before the other pairs.
  def test_a_pair_without_a_base_does_not_bring_back_a_deletion
    existing, fresh = trees("existing", "fresh")
    write_file(@main, "memory/x.md", "x\n")
    write_file(@main, "memory/k.md", "k\n")
    assert_equal 0, wt("sync", dir: existing).first
    write_file(fresh, "memory/x.md", "x\n")
    write_file(fresh, "memory/k.md", "k\n")
    Wt::Pairs.new(Wt::Repository.discover(@main)).register(fresh)
    File.delete(File.join(existing, "memory/k.md"))

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    [@main, existing, fresh].each { assert_equal({"memory" => :directory, "memory/x.md" => "x\n"}, files(it), it) }
    # The same pair with a file of its own is left to wt attach and not touched.
    other = trees("other").first
    write_file(other, "memory/mine.md", "mine\n")
    Wt::Pairs.new(Wt::Repository.discover(@main)).register(other)
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 10, code, out
    assert_includes out, "[UNREGISTERED] #{other}: its shared files differ from the hub: memory/mine.md\n"
    assert_equal ["mine.md"], Dir.children(File.join(other, "memory"))
  end

  # A refusal before Unison synchronizes no pair: it is the last result of every pair, whichever
  # replica causes it (decision of the user of 2026-12-13).
  def test_a_refusal_of_sync_all_is_the_last_result_of_every_pair
    first, second = trees("first", "second")
    synchronized(first, second)
    git(second, "init", "-q", "memory/tool")

    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    results = JSON.parse(File.read(File.join(@state, "state", "results.json")))["pairs"]

    assert_equal [["error", 20], ["error", 20]], [first, second].map { results[pair_id(it)].values_at("outcome", "code") }
  end

  # Exit code 10 of a worktree left to attach wins over 11, but the message still says that the
  # replicas of the pairs differ, and where.
  def test_an_unregistered_worktree_does_not_hide_the_pairs_that_differ
    first, second = trees("first", "second")
    synchronized(first, second)
    configure(max_passes: 1)
    different = trees("different").first
    write_file(different, "memory/mine.md", "mine\n")
    write_file(second, "memory/late.md", "late\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal 10, code, out
    assert_includes err, "run 'wt attach' for it; the replicas of the pairs still differ: memory/late.md\n"
  end

  def test_the_passes_stop_at_max_passes_without_losing_data
    first, second = trees("first", "second")
    synchronized(first, second)
    configure(max_passes: 1)
    write_file(second, "memory/a.md", "from second\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [11, "wt: the replicas still differ after 1 passes (max_passes): memory/a.md\n"], [code, err]
    assert_equal "[OK] #{first}: synchronization complete\n[OK] #{second}: synchronization complete\n", out
    assert_equal ["a\n", "from second\n", "from second\n"],
      [first, @main, second].map { File.read(File.join(it, "memory/a.md")) }

    code, _, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal "from second\n", File.read(File.join(first, "memory/a.md"))
  end

  # T12: the second command waits for the lock, then runs on the replicas the first one left.
  def test_t12_sync_all_waits_for_the_lock_of_another_process
    first, second = trees("first", "second")
    synchronized(first, second)
    configure(lock_timeout_seconds: 60)
    write_file(first, "memory/a.md", "from first\n")
    before = shared(@main, first, second)
    lock = File.join(@state, "sync.lock")

    File.open(lock, File::RDWR) do |file|
      file.flock(File::LOCK_EX)
      stdin, stdout, stderr, process = Open3.popen3(clean_env, *wt_command("sync", "--all"), chdir: @main,
        unsetenv_others: true)
      @processes << process
      stdin.close
      wait_until { open_by?(process.pid, lock) }
      sleep 0.5

      assert process.alive?, "wt did not wait for the lock"
      assert_equal before, shared(@main, first, second)
      file.flock(File::LOCK_UN)

      assert_equal [0, ""], [process.value.exitstatus, stderr.read]
      assert_includes stdout.read, "All replicas hold the same files after 1 pass\n"
    end
    [@main, first, second].each { assert_equal "from first\n", File.read(File.join(it, "memory/a.md")), it }
  end

  # T12
  def test_t12_two_sync_all_started_together_both_succeed_and_the_replicas_converge
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(first, "memory/first.md", "first\n")
    write_file(second, "memory/second.md", "second\n")
    write_file(@main, "memory/a.md", "hub\n")

    processes = [@main, first].map do |dir|
      stdin, stdout, stderr, process = Open3.popen3(clean_env, *wt_command("sync", "--all"), chdir: dir,
        unsetenv_others: true)
      @processes << process
      stdin.close
      [stdout, stderr, process]
    end

    processes.each do |stdout, stderr, process|
      assert_equal [0, ""], [process.value.exitstatus, stderr.read], stdout.read
    end
    expected = {"memory" => :directory, "memory/a.md" => "hub\n", "memory/first.md" => "first\n",
                "memory/second.md" => "second\n"}
    [@main, first, second].each { assert_equal expected, files(it), it }
  end

  # T13: the replicas are the same at the first reading, and a file appears before the second one.
  def test_t13_a_replica_that_changes_while_wt_compares_is_not_converged
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(@main, "memory/b.md", "b\n")
    late = {at: "sync.compare_again", write: [File.join(second, "memory/late.md"), "late\n"]}

    code, out, err = wt_at([late, {at: "sync.compare_reading"}], "sync", "--all", dir: @main)

    assert_equal [11, "wt: a replica changed while wt compared the replicas: not converged: memory/late.md\n"],
      [code, err]
    refute_includes out, "All replicas"
    assert_equal 6, fired.count(1), "one pass, two readings of three replicas"
    assert_equal ["b\n", "b\n"], [first, second].map { File.read(File.join(it, "memory/b.md")) }
    assert_equal [false, false, true], [@main, first, second].map { File.exist?(File.join(it, "memory/late.md")) }

    code, _, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    [@main, first].each { assert_equal "late\n", File.read(File.join(it, "memory/late.md")) }
  end

  # ICH-894: one reading for the checks, the versions and the names of `wt log`, and two to compare the replicas,
  # however many worktrees there are.
  def test_a_synchronization_without_changes_opens_each_file_three_times
    needs_ruby("the point counts the calls of File.open")
    trees = trees("first", "second")
    synchronized(*trees)
    points = [@main, *trees].map { {at: "file.open #{File.join(it, "memory/a.md")}"} }

    code, out, err = wt_at(points, "sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal({0 => 3, 1 => 3, 2 => 3}, fired.tally)
  end

  # T34
  def test_t34_unregistered_worktrees_are_registered_only_when_they_agree_with_the_hub
    write_file(@main, "memory/a.md", "a\n")
    write_file(@main, "memory/sub/b.md", "b\n")
    empty, same, different = trees("empty", "same", "different")
    write_file(same, "memory/a.md", "a\n")
    write_file(different, "memory/a.md", "mine\n")
    write_file(different, "memory/only.md", "only\n")
    before = snapshot(different)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [10, "wt: a worktree with its own shared files is not registered: run 'wt attach' for it\n"],
      [code, err]
    [empty, same].each do |tree|
      assert_includes out, "[REGISTERED] #{tree}: new pair #{pair_id(tree)}\n[OK] #{tree}: synchronization complete\n"
      assert_equal files(@main), files(tree), tree
    end
    assert_includes out, "[UNREGISTERED] #{different}: its shared files differ from the hub: " \
                         "memory/a.md, memory/only.md\n  action: wt attach #{Shellwords.escape(different)}\n"
    assert_equal before, snapshot(different)
    refute_path_exists marker(different)
    assert_equal [empty, same].map { [it].pack("m0") }, registry["pairs"].map { it["worktree"] }
    refute_path_exists File.join(@main, "memory/only.md")
    assert_equal "a\n", File.read(File.join(@main, "memory/a.md"))
  end

  # A conflict ends the pass in course and stops the passes: a second pass would bring the file of
  # the second worktree to the first one.
  def test_a_conflict_in_one_pair_keeps_the_other_pairs_and_stops_the_passes
    first, second = trees("first", "second")
    synchronized(first, second)
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@main, "memory/b.md", "b\n")
    write_file(second, "memory/a.md", "second\n")
    write_file(second, "memory/c.md", "c\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are; " \
                      "other worktrees may still have different versions\n"], [code, err]
    assert_equal "[OK] #{first}: synchronization complete\n" \
                 "[CONFLICT] #{second}: memory/a.md (merge conflict)\n" \
                 "  id: #{conflict_id("memory/a.md")}\n" \
                 "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(second)} --manual\n" \
                 "[PARTIAL] #{second}: other non-conflicting paths synchronized\n", out
    assert_equal({"memory" => :directory, "memory/a.md" => "hub\n", "memory/b.md" => "b\n"}, files(first))
    assert_equal({"memory" => :directory, "memory/a.md" => "hub\n", "memory/b.md" => "b\n", "memory/c.md" => "c\n"},
      files(@main))
    assert_equal({"memory" => :directory, "memory/a.md" => "second\n", "memory/b.md" => "b\n",
                   "memory/c.md" => "c\n"}, files(second))
    # The conflict stopped the passes: the replicas did not converge, and JSON says it with false.
    code, out, = wt("sync", "--all", "--json", dir: @main)

    assert_equal [10, 1, false], [code, *JSON.parse(out).values_at("passes", "converged")]
  end

  # A prunable worktree, and a locked one whose directory is gone (E17: Git does not call it prunable).
  def test_missing_and_prunable_worktrees_are_skipped
    first, prunable, locked = trees("first", "prunable", "locked")
    synchronized(first, prunable, locked)
    git(@main, "worktree", "lock", locked)
    FileUtils.rm_rf([prunable, locked])
    write_file(@main, "memory/a.md", "hub\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal "[OK] #{first}: synchronization complete\n" \
                 "[SKIPPED] #{prunable}: missing or prunable worktree, not synchronized\n" \
                 "[SKIPPED] #{locked}: missing or prunable worktree, not synchronized\n" \
                 "All replicas hold the same files after 1 pass\n", out
    assert_equal "hub\n", File.read(File.join(first, "memory/a.md"))
    refute_path_exists prunable
    refute_path_exists locked
  end

  # The directory of a locked worktree removed and made again as a plain directory: Git does not
  # call it prunable, but it has no .git file and Git does not answer there for that worktree (E17).
  def test_a_locked_worktree_whose_directory_was_made_again_is_skipped
    first, locked = trees("first", "locked")
    synchronized(first, locked)
    git(@main, "worktree", "lock", locked)
    FileUtils.rm_rf(locked)
    write_file(locked, "memory/a.md", "a plain directory\n")
    write_file(@main, "memory/a.md", "hub\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out, "[SKIPPED] #{locked}: missing or prunable worktree, not synchronized\n"
    assert_equal ["hub\n", "a plain directory\n"], [first, locked].map { File.read(File.join(it, "memory/a.md")) }
  end

  # E35: a linked worktree with a line break in its path is an error of its own pair, before any
  # write: it is not registered, and the other pairs are synchronized.
  def test_a_worktree_with_a_line_break_in_its_path_is_an_error_of_its_pair_only
    first = trees("first").first
    broken = add_worktree(@main, File.join(sandbox, "linked\ntree"), "--detach")
    write_file(@main, "memory/a.md", "a\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_includes out, "#{broken.gsub("\n", "\\n")}: wt does not synchronize a directory whose path contains a line break"
    assert_equal "a\n", File.read(File.join(first, "memory/a.md"))
    refute_path_exists File.join(broken, "memory")
    refute_path_exists marker(broken)
    assert_equal [first], registry["pairs"].map { it["worktree"].unpack1("m0").force_encoding(Encoding::UTF_8) }
  end

  # One pass: the file of the second worktree is pending for the hub, not for the first worktree.
  def test_dry_run_all_shows_one_pass_and_changes_nothing
    first, second = trees("first", "second")
    synchronized(first, second)
    clean = add_worktree(@main, File.join(sandbox, "clean"), "--detach")
    write_file(@main, "memory/new.md", "new\n")
    write_file(second, "memory/second.md", "second\n")
    # A simulation runs on copies of the archives (E34): the replicas, the archives with their dates,
    # the registry with their fingerprint and the results stay as they are; no copy is left.
    archives = -> { Dir.glob(File.join(@state, "pairs", "*", "ar*")).sort.to_h { [it, [File.binread(it), File.mtime(it)]] } }
    unchanged = -> { [shared(@main, first, second, clean), archives.call, registry, results, File.exist?(File.join(@state, "tmp"))] }
    before = unchanged.call

    code, out, err = wt("sync", "--all", "--dry-run", dir: @main)

    assert_equal [0, ""], [code, err]
    lines = out.lines(chomp: true)

    assert_equal ["[PENDING] #{first}: create memory/new.md"], lines.grep(/\A\[PENDING\] #{Regexp.escape(first)}:/)
    assert_equal ["[PENDING] #{second}: create memory/new.md", "[PENDING] #{second}: create memory/second.md"],
      lines.grep(/\A\[PENDING\] #{Regexp.escape(second)}:/).sort
    assert_equal ["[PENDING] #{clean}: create memory/a.md", "[PENDING] #{clean}: create memory/new.md",
      "[PENDING] #{clean}: not registered yet; wt sync will register it"],
      lines.grep(/\A\[PENDING\] #{Regexp.escape(clean)}:/).sort
    refute_includes out, "All replicas"
    assert_equal before, unchanged.call
    refute_path_exists marker(clean)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "[REGISTERED] #{clean}: new pair "
    expected = {"memory" => :directory, "memory/a.md" => "a\n", "memory/new.md" => "new\n",
                "memory/second.md" => "second\n"}
    [@main, first, second, clean].each { assert_equal expected, files(it), it }
  end

  def test_dry_run_all_with_a_pending_conflict_exits_with_10
    first, second = trees("first", "second")
    synchronized(first, second)
    # Permissions changed in two ways stay a conflict for the simulation, where a change of
    # contents on both sides is a merge (auto_merge_text).
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(first, "memory/a.md"))
    before = shared(@main, first, second)

    code, out, err = wt("sync", "--all", "--dry-run", dir: @main)

    assert_equal 10, code
    assert_equal "wt: unresolved conflict: the conflicting paths were left as they are\n", err
    assert_includes out, "[CONFLICT] #{first}: memory/a.md (properties changed on both sides)\n"
    refute_includes out, "[PARTIAL]"
    assert_equal before, shared(@main, first, second)
  end

  def test_json_and_quiet_with_all
    first, second, different, gone = trees("first", "second", "different", "gone")
    write_file(@main, "memory/a.md", "a\n")
    write_file(different, "memory/a.md", "mine\n")
    git(@main, "worktree", "lock", gone)
    FileUtils.rm_rf(gone)

    code, out, err = wt("sync", "--all", "--json", dir: @main)
    report = JSON.parse(out)

    assert_equal [10, ""], [code, err]
    assert_equal 1, out.lines.size
    assert_equal({"ok" => false, "code" => 10, "all" => true, "dry_run" => false, "passes" => 1, "converged" => false,
                   "message" => "a worktree with its own shared files is not registered: run 'wt attach' for it",
                   "deleted" => [], "orphans" => [], "leftovers" => [], "warnings" => []},
      report.except("pairs", "unregistered", "skipped"))
    assert_equal [first, second], report["pairs"].map { it["worktree"] }
    assert_equal({"worktree" => first, "id" => pair_id(first), "registered" => true, "would_register" => false,
                   "outcome" => "ok", "conflicts" => [], "errors" => [], "pending" => []}, report["pairs"].first)
    assert_equal [{"worktree" => different, "paths" => ["memory/a.md"], "permissions" => [],
                   "action" => "wt attach #{Shellwords.escape(different)}"}], report["unregistered"]
    assert_equal [{"worktree" => gone, "reason" => "missing or prunable worktree"}], report["skipped"]
    # The replicas of the pairs agree, but the worktree to attach holds other files.
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 10, code
    refute_includes out, "All replicas"

    File.delete(File.join(different, "memory/a.md"))
    write_file(@main, "memory/a.md", "b\n")

    assert_equal [0, "", ""], wt("sync", "--all", "--quiet", dir: @main)
    [first, second, different].each { assert_equal "b\n", File.read(File.join(it, "memory/a.md")), it }
  end

  # Archives that disappeared stop that pair before Unison (T19); the other pairs of the pass go on.
  def test_an_error_in_one_pair_keeps_the_other_pairs_of_the_pass
    first, second = trees("first", "second")
    synchronized(first, second)
    id = pair_id(first)
    dir = File.join(@state, "pairs", id)
    Dir.children(dir).grep(ARCHIVE).each { File.delete(File.join(dir, it)) }
    write_file(@main, "memory/a.md", "hub\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_equal "[ERROR] #{first}: pair #{id} (#{first}): the Unison archives changed or disappeared since the last " \
                 "synchronization; recovery needed, nothing was synchronized; 'wt attach #{Shellwords.escape(first)}' " \
                 "starts a new base: a union, where a file deleted since the last synchronization comes back and a " \
                 "file changed on one side only becomes a conflict\n" \
                 "[OK] #{second}: synchronization complete\n", out
    assert_equal ["a\n", "hub\n"], [first, second].map { File.read(File.join(it, "memory/a.md")) }
    assert_equal [["error", 20], ["ok", 0]],
      [first, second].map { results["pairs"][pair_id(it)].values_at("outcome", "code") }
  end

  # ICH-738: the first run of Unison for w1 stops on confirmbigdel (handoff.md), and the retry with
  # confirmbigdel=false finds the worktree without .git and without memory/b.md. It does not run
  # Unison again: the pair is an error and memory/b.md stays in the hub and in the other worktree.
  def test_the_retry_after_confirmbigdel_does_not_run_on_a_worktree_that_lost_its_git
    first, second = trees("w1", "w2")
    synchronized_with_files(first, second)
    id = pair_id(first)
    env = unison_after(first, 1, %w[.git memory/b.md])
    File.delete(File.join(first, "handoff.md"))

    code, out, err = wt("sync", "--all", dir: @main, env:)

    assert_equal 20, code, out
    assert_equal "wt: synchronization failed\n", err
    assert_equal ["error", 20], results["pairs"][id].values_at("outcome", "code")
    assert_includes out, "[ERROR] #{first}: pair #{id} (#{first}): the worktree is no longer one that Git can use " \
                         "(it may be being removed); Unison did not start"
    assert_equal "b\n", File.read(File.join(@main, "memory/b.md"))
    assert_equal "b\n", File.read(File.join(second, "memory/b.md"))
  end

  # The same after the successful run of w1, before the second pass of `wt sync --all`: the pass
  # stops with the error of the pair and memory/b.md stays in the hub and in the other worktree.
  def test_the_second_pass_does_not_run_on_a_worktree_that_lost_its_git
    first, second = trees("w1", "w2")
    synchronized_with_files(first, second)
    id = pair_id(first)
    env = unison_after(first, 2, %w[.git memory/b.md])
    File.delete(File.join(first, "handoff.md"))

    code, out, err = wt("sync", "--all", dir: @main, env:)

    assert_equal 20, code, out
    assert_equal "wt: synchronization failed\n", err
    assert_equal ["error", 20], results["pairs"][id].values_at("outcome", "code")
    assert_includes out, "[ERROR] #{first}: pair #{id} (#{first}): the worktree is no longer one that Git can use " \
                         "(it may be being removed); Unison did not start"
    refute_path_exists File.join(first, "memory/b.md")
    assert_equal "b\n", File.read(File.join(@main, "memory/b.md"))
    assert_equal "b\n", File.read(File.join(second, "memory/b.md"))
  end

  # A simulation runs Unison too: a worktree that lost .git after wt read the list of the worktrees
  # gets no simulation, as it gets no run (finding 4 of the review of PR #16). The stand-in unison
  # removes the .git of the second worktree after the simulation of the first one.
  def test_a_simulation_does_not_run_on_a_worktree_that_lost_its_git
    first, second = trees("w1", "w2")
    synchronized_with_files(first, second)
    id = pair_id(second)
    env = unison_after(first, 1, [File.join("..", File.basename(second), ".git")])

    code, out, err = wt("sync", "--all", "--dry-run", dir: @main, env:)

    assert_equal 20, code, out
    assert_equal "wt: synchronization failed\n", err
    assert_includes out, "[ERROR] #{second}: pair #{id} (#{second}): the worktree is no longer one that Git can use " \
                         "(it may be being removed); Unison did not start"
    refute_path_exists File.join(second, ".git")
  end

  private

  # The hub with memory/a.md, memory/b.md and handoff.md, registered and copied to +trees+.
  def synchronized_with_files(*trees)
    write_file(@main, "memory/a.md", "a\n")
    write_file(@main, "memory/b.md", "b\n")
    write_file(@main, "handoff.md", "handoff\n")
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    trees.each { assert_equal "b\n", File.read(File.join(it, "memory/b.md")), it }
  end

  # The real unison, before a wrapper of the PATH of a command replaces it.
  def unison_program
    ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { File.join(it, "unison") }.find { File.executable?(it) } or
      flunk "unison not found in PATH"
  end

  # The environment of a command whose PATH runs the real Unison and, after the +run+th invocation
  # with +tree+ as a root, removes +paths+ from +tree+, as `git worktree remove` would do.
  def unison_after(tree, run, paths)
    bin = FileUtils.mkdir_p(File.join(sandbox, "bin-#{run}")).first
    count = File.join(sandbox, "unison-count-#{run}")
    removes = paths.map { Shellwords.escape(File.join(tree, it)) }.join(" ")
    File.write(File.join(bin, "unison"), <<~SH, perm: 0o755)
      #!/bin/sh
      #{Shellwords.escape(unison_program)} "$@"
      code=$?
      for arg in "$@"; do
        if [ "$arg" = #{Shellwords.escape("#{tree}/")} ]; then
          echo x >> #{Shellwords.escape(count)}
          if [ "$(wc -l < #{Shellwords.escape(count)})" -eq #{run} ]; then
            rm -f #{removes}
          fi
          break
        fi
      done
      exit "$code"
    SH
    {"PATH" => [bin, clean_env.fetch("PATH")].join(File::PATH_SEPARATOR)}
  end

  def wait_until(seconds = 20)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      flunk "timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
  end
end
