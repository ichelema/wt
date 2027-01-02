# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# `wt log` and the history that every synchronization writes (ICH-801; WT_PLAN.md, sections 2 and 3),
# with real Git worktrees and the real Unison: which run leaves an entry, what stays after a pair is
# gone, and a history that never stops a synchronization.
class LogTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /
  TIME = /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/
  AFTER_LABEL = /\] #{TIME} /n
  USAGE = "Usage: wt log [<file>]"
  NOT_INITIALIZED = "wt: wt is not initialized in this repository: run 'wt init'\n"
  LINES = (1..9).map { "l#{it}\n" }.freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def sync(*args, dir: @tree) = wt("sync", *args, dir:)

  def log(*args, dir: @main, env: {}) = wt("log", *args, dir:, env:)

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def history = File.join(@state, "state", "history.jsonl")

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  # The lines of `wt log`, which exits with +code+, without the time.
  def logged(dir: @main, code: 0)
    status, out, err = log(dir:)

    assert_equal [code, code.zero?], [status, err.empty?], err
    out.b.lines(chomp: true).map { it.force_encoding(Encoding::UTF_8) }.each { assert_match(/\A(\[(OK|CONFLICT|ERROR)\] |  )/n, it.b) }
      .map { it.b.sub(AFTER_LABEL, "] ").force_encoding(Encoding::UTF_8) }
  end

  # A first synchronization, which leaves its entry: "new pair, 1 change".
  def synchronized(files = {"memory/a.md" => "a\n"}, tree = @tree)
    files.each { |relative, content| write_file(@main, relative, content) }
    code, out, err = sync(dir: tree)

    assert_equal [0, ""], [code, err], out
  end

  # A first synchronization copies the whole directory memory/: one change, whatever it holds.
  def registered(tree = @tree, files: ["memory/a.md"]) = ["[OK] #{tree}: new pair, 1 change", *files.map { "  created: #{it}" }]

  def conflicting(path = "memory/a.md", tree = @tree)
    write_file(@main, path, "hub\n")
    write_file(tree, path, "worktree\n")

    assert_equal 10, sync(dir: tree).first
    conflict_id(path, tree)
  end

  def test_a_synchronization_leaves_an_entry_only_when_it_brings_news
    assert_equal [0, "No synchronizations recorded\n", ""], log
    synchronized

    assert_equal registered, logged
    before = frozen(File.dirname(history))["history.jsonl"]
    assert_equal 0, sync.first
    assert_equal 0, sync("--all").first
    write_file(@main, "memory/b.md", "b\n")
    assert_equal 0, sync("--dry-run").first
    assert_equal 0, wt("status", dir: @main).first

    assert_equal before, frozen(File.dirname(history))["history.jsonl"]
    write_file(@tree, "memory/c.md", "c\n")
    File.unlink(File.join(@tree, "memory/a.md"))
    assert_equal 0, sync("--all").first

    assert_equal [*registered, "[OK] #{@tree}: 3 changes", "  deleted: memory/a.md", "  created: memory/b.md", "  created: memory/c.md"], logged
    data = JSON.parse(File.readlines(history).last)

    assert_equal [1, pair_id, "ok", 0], data.values_at("version", "pair", "outcome", "code")
    assert_match TIME, data["time"]
  end

  def test_an_automatic_merge_names_the_file
    synchronized("memory/a.md" => LINES.join, "memory/b.md" => "b\n")
    write_file(@main, "memory/a.md", ["hub\n", *LINES.drop(1)].join)
    write_file(@tree, "memory/a.md", [*LINES.take(8), "worktree\n"].join)
    assert_equal 0, sync.first

    assert_equal [*registered(files: ["memory/a.md", "memory/b.md"]), "[OK] #{@tree}: 1 change", "  merged: memory/a.md"], logged
  end

  # The hooks synchronize at every turn: the same open conflict, or the same error, is there once.
  def test_a_conflict_is_there_once_until_wt_resolve_closes_it
    synchronized
    id = conflicting
    opened = [*registered, "[CONFLICT] #{@tree}: 1 conflict", "  conflict: memory/a.md (merge conflict) #{id}"]
    3.times { assert_equal 10, sync("--all").first }

    assert_equal opened, logged
    assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first
    assert_equal 0, wt("resolve", "memory/a.md", "--root", dir: @tree).first

    assert_equal [*opened, "[OK] #{@tree}: synchronization complete", "  resolved: memory/a.md"], logged
  end

  # A file that changes while a conflict stays open is news.
  def test_a_change_next_to_an_open_conflict
    synchronized
    id = conflicting
    write_file(@main, "memory/b.md", "b\n")
    assert_equal 10, sync.first

    assert_equal ["[CONFLICT] #{@tree}: 1 change, 1 conflict", "  created: memory/b.md", "  conflict: memory/a.md (merge conflict) #{id}"], logged.last(3)
  end

  def test_an_error_is_there_once
    synchronized
    # A refusal before Unison, for one pair and for all of them.
    git(@tree, "init", "-q", File.join(@main, "memory", "nested"))
    message = "error: #{@main}: memory/nested/.git is a Git repository inside a shared path; wt does not synchronize it"
    2.times { assert_equal 20, sync.first }
    assert_equal 20, sync("--all").first

    assert_equal [*registered, "[ERROR] #{@tree}: 1 error", "  #{message}"], logged
    FileUtils.rm_rf(File.join(@main, "memory", "nested"))
    assert_equal 0, sync.first

    assert_equal "[OK] #{@tree}: synchronization complete", logged.last
  end

  def test_attach_and_remove_and_the_entries_that_stay_after_them
    write_file(@main, "memory/a.md", "a\n")
    assert_equal 0, wt("attach", @tree, dir: @main).first
    write_file(@tree, "memory/b.md", "b\n")
    assert_equal 0, wt("remove", @tree, dir: @main).first
    expected = [*registered, "[OK] #{@tree}: 1 change", "  created: memory/b.md"]

    assert_equal expected, logged
    # A pair whose worktree Git removed: the next synchronization deletes it as an orphan.
    orphan = tree("orphan")
    synchronized({}, orphan)
    git(@main, "worktree", "remove", "--force", orphan)
    code, out, = sync("--all", dir: @main)

    assert_equal 0, code
    assert_includes out, "[DELETED] #{orphan}"
    assert_equal [*expected, *registered(orphan, files: ["memory/a.md", "memory/b.md"])], logged
  end

  # A new pair is registered once, whatever the passes that follow in the same command (finding #1 of
  # the review of PR #20). The worktree added without the hook gets its pair from wt sync --all.
  def test_the_passes_after_a_registration_do_not_register_again
    synchronized
    write_file(@tree, "memory/b.md", "b\n")
    fresh = tree("fresh")
    code, out, = sync("--all", dir: @main)

    assert_equal 0, code
    assert_equal ["[REGISTERED] #{fresh}: new pair #{pair_id(fresh)}"], out.lines(chomp: true).grep(/REGISTERED/)
    assert_includes out, "after 2 passes"
    created = "  created: memory/b.md"
    assert_equal [*registered, "[OK] #{@tree}: 1 change", created, *registered(fresh), "[OK] #{fresh}: 1 change", created].sort, logged.sort
  end

  # The pass after the registration has nothing to do for the new pair: it leaves no entry.
  def test_a_pass_with_nothing_to_do_after_a_registration
    first, second = tree("first"), tree("second")
    write_file(@main, "memory/a.md", "a\n")
    # The hub changes after the first pair ran: a second pass, which only the first pair needs.
    late = {at: "pairs.synchronized", call: 1, write: [File.join(@main, "memory/late.md"), "late\n"]}
    code, out, = wt_at(late, "sync", "--all", dir: @main)

    assert_equal 0, code, out
    assert_equal "late\n", File.read(File.join(first, "memory/late.md")), "no second pass"
    lines = logged

    assert_equal 3, lines.grep(/new pair/).size, lines.inspect
    [@tree, first, second].each { |dir| assert_equal 1, lines.grep(/#{Regexp.escape(dir)}: new pair/).size, dir }
    assert_empty lines.grep(/synchronization complete/)
  end

  def test_the_stop_hook
    synchronized
    write_file(@tree, "memory/b.md", "b\n")
    input = JSON.generate("session_id" => "s1", "hook_event_name" => "Stop", "cwd" => @tree, "stop_hook_active" => false)

    2.times { assert_equal 0, wt_hook("stop", input, dir: @tree).first }

    assert_equal [*registered, "[OK] #{@tree}: 1 change", "  created: memory/b.md"], logged
  end

  # Decision of the user of 2026-12-22: a file may change here for a merge of another pair.
  def test_a_linked_worktree_shows_the_entries_of_every_worktree
    other = add_worktree(@main, File.join(@main, ".wts", "other"), "--detach")
    synchronized
    synchronized({}, other)
    expected = [*registered, *registered(".wts/other")]

    [@main, @tree, other, File.join(@tree, "memory")].each { assert_equal expected, logged(dir: it), it }
  end

  def test_it_only_reads_and_takes_no_lock
    synchronized
    conflicting
    before = frozen
    File.open(File.join(@state, "sync.lock"), File::RDWR) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_equal 0, log.first
      # The lock_timeout_seconds of the configuration is 30.
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
    end
    assert_equal before, frozen
  end

  def test_a_broken_line_stops_no_synchronization
    synchronized
    File.write(history, "{\"version\":1,\"ti", mode: "a")
    message = "#{history}:2: not a valid entry; the next entry that wt writes removes it"

    assert_equal 0, sync.first
    code, out, err = log

    assert_equal [20, "wt: #{message}\n"], [code, err]
    assert_equal ["[OK] ", "[ERROR] #{message}"], [out.lines.first[0, 5], out.lines.last.chomp]
    write_file(@main, "memory/b.md", "b\n")
    assert_equal 0, sync.first

    assert_equal [*registered, "[OK] #{@tree}: 1 change", "  created: memory/b.md"], logged
  end

  # Decision of the user of 2026-12-22: a warning, and the code of the synchronization.
  def test_a_history_that_cannot_be_written_is_a_warning
    synchronized
    File.unlink(history)
    Dir.mkdir(history)
    warning = "cannot write the history in #{history}: Is a directory"
    write_file(@main, "memory/b.md", "b\n")
    code, out, err = sync

    assert_equal [0, ""], [code, err]
    assert out.start_with?("[WARNING] #{warning}"), out
    assert_includes out, "[OK] #{@tree}: synchronization complete\n"
    write_file(@main, "memory/c.md", "c\n")
    code, out, = sync("--quiet")

    assert_equal [0, 1], [code, out.lines.size]
    assert out.start_with?("[WARNING] #{warning}"), out
    write_file(@main, "memory/d.md", "d\n")
    document = JSON.parse(sync("--json")[1])

    assert_equal [true, 1], [document["ok"], document["warnings"].size]
    # A refusal before Unison raises: the warning is not lost.
    git(@tree, "init", "-q", File.join(@main, "memory", "nested"))
    code, out, err = sync

    assert_equal 20, code
    assert out.start_with?("[WARNING] #{warning}"), out
    assert_includes err, "is a Git repository inside a shared path"
    FileUtils.rm_rf(File.join(@main, "memory", "nested"))
    code, _, err = log

    assert_equal 20, code
    assert err.start_with?("wt: cannot read #{history}: Is a directory"), err
    # The removal is not blocked either.
    assert_equal 0, wt("remove", @tree, dir: @main).first
  end

  # A file that may not grow stops the write in the middle of the line, like a full disk: what was there
  # stays as it was. The history is the largest file that this command writes, so it alone meets the limit;
  # only the soft limit is lower, and coverage_child.rb raises it again for its own file.
  def test_a_write_that_stops_halfway_is_taken_back
    synchronized
    File.write(history, File.readlines(history).last * 300, mode: "a")
    before = File.binread(history)
    write_file(@main, "memory/b.md", "b\n")
    # Without the trap the signal XFSZ would end wt.
    code, out, = run_clean("/bin/sh", "-c", "trap '' XFSZ; exec \"$@\"", "sh", *wt_command("sync"),
      dir: @tree, rlimit_fsize: [before.bytesize + 10, Process.getrlimit(:FSIZE).last])

    assert_equal 0, code
    assert_includes out, "[WARNING] cannot write the history in #{history}: File too large"
    assert_equal before, File.binread(history)
    assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
  end

  # The history first, then the last result: a kill in between repeats the entry, and never loses it.
  def test_a_kill_after_the_history_repeats_the_entry
    synchronized
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@tree, "memory/a.md", "worktree\n")

    assert_nil wt_at({at: "pairs.record", kill: "KILL"}, "sync", dir: @tree).first
    assert_equal 10, sync.first
    id = conflict_id("memory/a.md")
    conflict = ["[CONFLICT] #{@tree}: 1 conflict", "  conflict: memory/a.md (merge conflict) #{id}"]

    assert_equal [*registered, *conflict, *conflict], logged
  end

  # The second run of Unison, which follows a merge, stops with an error: the merge is still there.
  def test_an_error_after_a_merge_keeps_the_merge
    synchronized("memory/a.md" => LINES.join, "memory/b.md" => "b\n")
    write_file(@main, "memory/a.md", ["hub\n", *LINES.drop(1)].join)
    write_file(@tree, "memory/a.md", [*LINES.take(8), "worktree\n"].join)
    code, = wt_at({at: "pairs.synchronize", call: 2, raise: "boom"}, "sync", dir: @tree)

    assert_equal 20, code
    assert_equal ["[ERROR] #{@tree}: 1 change, 1 error", "  merge not confirmed: memory/a.md", "  error: boom"], logged.last(3)
  end

  # Criterion of ICH-809: every file has its name, while Unison counts a new directory as one change
  # (section 14, E61). An empty directory and other permissions are changes too.
  def test_the_names_of_the_changed_files
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/x" => "file\n", "memory/old/deep.md" => "d\n", "memory/s/s.md" => "s\n")
    File.symlink("a.md", File.join(@tree, "memory/link"))
    write_file(@tree, "memory/new/one/two.md", "2\n")
    write_file(@tree, "memory/new/three.md", "3\n")
    FileUtils.mkdir_p(File.join(@main, "memory/empty/inside"))
    write_file(@main, "memory/a.md", "changed\n")
    File.chmod(0o600, File.join(@main, "memory/b.md"))
    File.chmod(0o700, File.join(@tree, "memory/s"))
    FileUtils.rm_r(File.join(@main, "memory/old"))
    File.unlink(File.join(@main, "memory/x"))
    write_file(@main, "memory/x/inside.md", "i\n")
    assert_equal 0, sync.first

    assert_equal ["  updated: memory/a.md", "  updated: memory/b.md", "  created: memory/empty/inside", "  created: memory/link",
      "  created: memory/new/one/two.md", "  created: memory/new/three.md", "  deleted: memory/old/deep.md", "  updated: memory/s",
      "  deleted: memory/x", "  created: memory/x/inside.md"].sort, logged.drop_while { !it.include?(" 8 changes") }.drop(1).sort
  end

  # Not a file that only one replica has as it is: the ones of a conflict, and the one that an agent
  # writes while Unison runs.
  def test_a_file_that_the_run_did_not_change_has_no_name
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@tree, "memory/a.md", "worktree\n")
    write_file(@main, "memory/b.md", "changed\n")
    late = {at: "pairs.synchronized", write: [File.join(@main, "memory/late.md"), "late\n"]}
    code, out, = wt_at(late, "sync", dir: @tree)

    assert_equal 10, code, out
    assert_equal ["[CONFLICT] #{@tree}: 1 change, 1 conflict", "  updated: memory/b.md"], logged.last(3).take(2)
    # It has its name when a synchronization copies it.
    assert_equal 10, sync.first
    assert_equal ["  created: memory/late.md", "  conflict: memory/a.md (merge conflict) #{conflict_id("memory/a.md")}"], logged.last(2)
  end

  # A merge, then the permissions that changed on one side: two runs of Unison, one line for the file.
  def test_a_merged_file_has_one_line
    synchronized("memory/a.md" => LINES.join)
    write_file(@main, "memory/a.md", ["hub\n", *LINES.drop(1)].join)
    write_file(@tree, "memory/a.md", [*LINES.take(8), "worktree\n"].join)
    File.chmod(0o600, File.join(@tree, "memory/a.md"))
    assert_equal 0, sync.first

    assert_equal ["[OK] #{@tree}: 2 changes", "  merged: memory/a.md"], logged.last(2)
  end

  # An error of the whole pair leaves no conflict in the last result: the conflict is open all the same,
  # and "resolved" comes only when the registry closes it.
  def test_a_conflict_is_resolved_only_when_the_registry_closes_it
    synchronized
    id = conflicting
    nested = File.join(@main, "memory", "nested")
    git(@tree, "init", "-q", nested)
    assert_equal 20, sync.first
    FileUtils.rm_rf(nested)
    assert_equal 10, sync.first

    assert_empty logged.grep(/resolved/)
    assert_equal "open", conflict_entries.fetch(id)["status"]
    # By hand, without `wt resolve`: the worktree takes the version of the hub.
    write_file(@tree, "memory/a.md", "hub\n")
    assert_equal 0, sync.first

    assert_equal ["[OK] #{@tree}: synchronization complete", "  resolved: memory/a.md"], logged.last(2)
  end

  # After Unison the names are for `wt log` only: a file that wt cannot read stops nothing by itself. The third
  # reading is the first one after it.
  def test_names_that_wt_cannot_tell
    synchronized
    write_file(@main, "memory/b.md", "b\n")
    code, out, err = wt_at({at: "manifest.states", call: 3, raise: "no"}, "sync", dir: @tree)

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_equal [*registered, "[OK] #{@tree}: 1 change"], logged
  end

  # Two worktrees with the same change: only the first one brings it to the hub.
  def test_a_change_that_another_worktree_brought_first_has_one_name
    other = tree("other")
    synchronized
    synchronized({}, other)
    [@tree, other].each do |root|
      write_file(root, "memory/a.md", "same\n")
      write_file(root, "memory/of-#{File.basename(root)}.md", "own\n")
    end
    assert_equal 0, sync("--all").first

    assert_equal 1, logged.count("  updated: memory/a.md")
  end

  # The leftovers of a killed merge leave the replicas before Unison runs: they are not deleted files, also when Unison
  # then deletes the directory that held them.
  def test_a_leftover_that_moved_has_no_name
    synchronized("memory/a.md" => "a\n", "memory/d/b.md" => "b\n")
    [@main, @tree].each { write_file(it, "memory/.unison.merge1-a.md", "left\n") }
    write_file(@tree, "memory/d/.unison.merge1-b.md", "left\n")
    FileUtils.rm_r(File.join(@main, "memory/d"))
    assert_equal 0, sync.first

    assert_equal ["[OK] #{@tree}: 1 change", "  deleted: memory/d/b.md"], logged.last(2)
  end

  # ICH-894: wt reads the replicas once before the first pair, and an agent takes back what it did before Unison looks at
  # it. The names are of what Unison transferred, in every replica and for every pair.
  def test_what_an_agent_takes_back_before_unison_has_no_name
    other = tree("other")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    synchronized({}, other)
    [@main, @tree, other].product(%w[changed deleted temporary]).each do |root, edit|
      path = File.join(root, "memory/a.md")
      temporary = "#{path}.tmp"
      case edit
      when "changed" then File.write(path, "edited\n")
      when "deleted" then File.delete(path)
      else File.write(temporary, "t\n")
      end
      write_file(@main, "memory/b.md", "#{root} #{edit}\n")
      back = {at: "pairs.synchronize", call: 1, write: [path, "a\n"], remove: [temporary]}
      code, out, = wt_at(back, "sync", "--all", dir: @main)

      assert_equal 0, code, out
      assert_equal [@tree, other].map { ["[OK] #{it}: 1 change", "  updated: memory/b.md"] }.sort,
        logged.last(4).each_slice(2).sort, "#{edit} in #{root}"
    end
  end

  # Findings #1 and #2 of the review of PR #29: a shared path that is called like an action of Unison, and a file whose
  # name is, up to a line break, the one of a file that an agent changes and puts back.
  def test_names_that_look_like_something_else
    write_file(@main, "properties for x/a.md", "a\n")
    assert_equal 0, wt("track", "properties for x", dir: @main).first
    synchronized("memory/a.md" => "a\n", "memory/a.md\nb.md" => "b\n")
    names = ["memory/a.md", "memory/a.md\nb.md", "properties for x/a.md"].map { "  created: #{it}\n" }

    assert_equal names.join, log[1].partition(": new pair, 2 changes\n").last

    write_file(@tree, "memory/a.md", "edited\n")
    write_file(@tree, "memory/a.md\nb.md", "changed\n")
    code, out, = wt_at({at: "pairs.synchronize", write: [File.join(@tree, "memory/a.md"), "a\n"]}, "sync", dir: @tree)

    assert_equal 0, code, out
    assert log[1].end_with?(": 1 change\n  updated: memory/a.md\nb.md\n"), log[1]
  end

  # Finding #4 of the review of PR #29: an agent deletes a file of the hub, the first pair brings the deletion to its
  # worktree, and the agent writes the file again before the second pair, whose worktree still has the old one.
  def test_a_file_that_comes_back_between_two_pairs
    other = tree("other")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    synchronized({}, other)
    path = File.join(@main, "memory/a.md")
    points = [{at: "pairs.synchronize", call: 1, remove: [path]}, {at: "pairs.record", call: 1, write: [path, "again\n"]}]
    code, out, = wt_at(points, "sync", "--all", dir: @main)

    assert_equal 0, code, out
    assert_equal ["  deleted: memory/a.md", "  updated: memory/a.md", "  created: memory/a.md"],
      logged.last(6).each_slice(2).map(&:last)
    assert_equal ["again\n"] * 3, [@main, @tree, other].map { File.read(File.join(it, "memory/a.md")) }
  end

  # A later pass reads the replicas again. A temporary file of the hub goes away before the first run of Unison; then an
  # agent deletes in the worktree the directory that held it, and Unison deletes it in the hub.
  def test_a_temporary_file_has_no_name_in_a_later_pass
    synchronized("memory/a.md" => "a\n", "memory/d/b.md" => "b\n")
    write_file(@main, "memory/d/b.md.tmp", "t\n")
    gone = {at: "pairs.synchronize", call: 1, remove: [File.join(@main, "memory/d/b.md.tmp")]}
    deleted = {at: "pairs.synchronized", call: 1, remove: [File.join(@tree, "memory/d")]}
    code, out, = wt_at([gone, deleted], "sync", "--all", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "after 2 passes"
    assert_equal ["[OK] #{@tree}: 1 change", "  deleted: memory/d/b.md"], logged.last(2)
  end

  # Section 14, E8: the size and the time of a file say nothing of its content, for the copy, the name and the
  # version alike.
  def test_a_rewrite_with_the_same_size_and_time_has_its_name_and_its_version
    synchronized("memory/a.md" => "aaaa\n")
    {@main => "bbbb\n", @tree => "cccc\n"}.each do |root, content|
      path = File.join(root, "memory/a.md")
      time = File.mtime(path)
      File.write(path, content)
      File.utime(time, time, path)
      assert_equal 0, sync("--all").first

      assert_equal [content] * 2, [@main, @tree].map { File.read(File.join(it, "memory/a.md")) }
      assert_equal ["[OK] #{@tree}: 1 change", "  updated: memory/a.md"], logged.last(2)
      assert_equal "+#{content}", log("memory/a.md")[1].lines.last
    end
  end

  def test_two_synchronizations_at_the_same_time
    trees = Array.new(4) { tree("t#{it}") }
    synchronized
    trees.each { synchronized({}, it) }
    rounds = 3
    rounds.times do |round|
      trees.each_with_index { |dir, index| write_file(dir, "memory/#{index}-#{round}.md", "x\n") }
      out = File.join(sandbox, "sync.out")
      pids = [@main, *trees.first(2)].map do |dir|
        Process.spawn(clean_env, *wt_command("sync", "--all"), chdir: dir, unsetenv_others: true, out: [out, "a"], err: %i[child out])
      end

      # Every run waits for the lock: none may end with an error.
      assert_equal [0], pids.map { Process.wait2(it).last.exitstatus }.uniq, File.read(out)
    end

    entries = File.readlines(history).map { JSON.parse(it) }
    # Each file leaves its worktree once and reaches the other four and the hub.
    expected = 5 + (rounds * trees.size * 5)

    assert_equal expected, entries.sum { it["changes"] }
    assert_equal 0, log.first
  end

  def test_a_path_that_is_not_utf8_or_holds_a_space_comes_back_byte_for_byte
    names = ["memory/two words.md", "memory/perché.md", "memory/caf\xE9.md"]
    names.each do |name|
      synchronized("memory/z.md" => "z\n", name => LINES.join)
      write_file(@main, name, ["hub\n", *LINES.drop(1)].join)
      write_file(@tree, name, [*LINES.take(8), "worktree\n"].join)
      assert_equal 0, sync.first

      assert_equal "  merged: #{name}".b, logged.last.b
    end
  end

  def test_inherited_git_variables_do_not_change_the_repository
    synchronized
    other = create_repo("other")
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}

    assert_equal log, log(env:)
    assert_equal log, log(dir: @tree, env:)
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»; WtCommand starts wt with LC_ALL=C).
  HostilePaths::NAMES.each do |name|
    define_method(:"test_log_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      linked = hostile.dir != hostile.main && !hostile.refusal && !hostile.unison_refusal
      if linked
        write_file(hostile.main, "memory/a.md", "a\n")
        assert_equal 0, wt("sync", dir: hostile.dir).first
      end

      code, out, err = wt_in(hostile, "log")

      refute_match BACKTRACE, err.b
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_includes err.b, hostile.refusal.b
      else
        expected = linked ? /\A\[OK\] #{TIME} #{Regexp.escape(hostile.dir.b)}: new pair, 1 change\n  created: memory\/a.md\n\z/n : /\ANo synchronizations recorded\n\z/n

        assert_equal [0, ""], [code, err]
        assert_match expected, out.b
      end
    end
  end

  def test_usage_errors
    [%w[x y], %w[--all], %w[--json], %w[--quiet]].each do |args|
      code, out, err = log(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, "#{USAGE}\n", args.inspect
    end
  end

  def test_help_lists_and_shows_log
    assert_match(/^  log \[<file>\] +Show the history of the synchronizations, or the saved versions of a shared file$/, wt("help", dir: @main)[1])
    code, out, err = wt("help", "log", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "#{USAGE}\n"
    assert_includes out, "last 1000 entries"
    assert_includes out, "Known limits: a synchronization interrupted by a signal"
    assert_equal [0, out, ""], log("--help")
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")

    assert_equal [20, "", NOT_INITIALIZED], log(dir: main)
    refute_path_exists File.join(main, ".git", "unison")
  end
end
