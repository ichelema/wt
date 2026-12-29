# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# A replica that changes while `wt sync` synchronizes it (ICH-808; WT_PLAN.md, sections 3, 5, 7 and
# 14, E66 and E67): wt tries once more, then exits with 11. Real Git worktrees and the real Unison;
# merge_pause.rb stops a merge helper at a known point, or makes every helper change a file.
class ConcurrentChangeTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  A = "memory/a.md"
  B = "memory/b.md"
  SUPPORT = File.join(WtCommand::ROOT, "test", "support")
  AGAIN = "run 'wt sync' again"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    kill if @pid
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def kill
    Process.kill("KILL", @pid)
    Process.wait(@pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  end

  def sync = wt("sync", dir: @tree)

  def read(dir, relative) = File.binread(File.join(dir, relative))

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def pair_dir = File.join(@state, "pairs", pair_id)

  # How many times Unison ran for the pair: its log has one heading for each.
  def unison_runs = File.binread(File.join(pair_dir, "unison.log")).scan(/^Unison .* log started at /).size

  def unison_files(*dirs) = dirs.flat_map { |dir| Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: dir) }

  # Nine numbered lines, with the line at every index of +changes+ replaced.
  def lines(changes = {})
    content = (1..9).map { "line #{it}\n" }
    changes.each { |index, text| content[index] = text }
    content.join
  end

  def synchronized(files)
    files.each { |relative, content| write_file(@main, relative, content) }
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    @runs = unison_runs
  end

  # The hub changes the first line of +path+ and the worktree the fifth: a clean merge, which leaves
  # the end of the file to the agent.
  def diverge(path = A)
    write_file(@main, path, lines(0 => "hub\n"))
    write_file(@tree, path, lines(4 => "worktree\n"))
  end

  def clash(path)
    write_file(@main, path, lines(4 => "hub\n"))
    write_file(@tree, path, lines(4 => "worktree\n"))
  end

  # exe/wt with the helpers of merge_pause.rb, loaded after the measurement of the coverage.
  def paused_command(*args)
    needs_ruby "it loads Ruby code into wt"
    wt_command(*args).then { |command| command.insert(command.size - args.size - 1, "-r", File.join(SUPPORT, "merge_pause.rb")) }
  end

  # Runs `wt <args>` with the helper of +path+ stopped +at+ a point of merge_pause_helper.rb, calls the
  # block there, then lets it go; with more paths it does so for each one, in order, and the block gets
  # the path. Returns [exit status, stdout, stderr].
  def wt_while(*args, at: "merge", path: A, dir: @tree, env: {})
    paths = Array(path)
    pause = Dir.mktmpdir("pause", sandbox)
    files = %w[out err].map { File.join(pause, it) }
    env = clean_env.merge("WT_TEST_PAUSE_DIR" => pause, "WT_TEST_PAUSE_AT" => at, "WT_TEST_PAUSE_PATH" => paths.join("\n"), **env)
    @pid = Process.spawn(env, *paused_command(*args), chdir: dir, unsetenv_others: true, out: files[0], err: files[1])
    paths.each_with_index do |name, index|
      suffix = index.zero? ? "" : index.to_s
      wait_until("the helper of #{name.inspect} did not pause") { File.exist?(File.join(pause, "paused#{suffix}")) }
      yield name
      File.write(File.join(pause, "release#{suffix}"), "")
    end
    status = nil
    wait_until("wt did not end") { status = Process.wait2(@pid, Process::WNOHANG)&.last }
    @pid = nil
    [status.exitstatus, *files.map { File.binread(it).force_encoding(Encoding::UTF_8) }]
  end

  # Runs `wt <args>` with every merge helper adding a line to +file+ +at+ a point of its work.
  def wt_changing(file, *args, at: "merge", dir: @tree)
    run_clean(*paused_command(*args), dir:, env: {"WT_TEST_CHANGE_FILE" => file, "WT_TEST_CHANGE_AT" => at})
  end

  def wait_until(message)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
    until yield
      flunk message if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.005
    end
  end

  def not_converged(path) = "wt: a shared file changed during the synchronization: not converged: #{path}; #{AGAIN}\n"

  def changed_line(path) = "[CHANGED] #{@tree}: #{path}: changed during the synchronization; #{AGAIN}\n"

  def last_result(tree = @tree)
    JSON.parse(File.read(File.join(@state, "state", "results.json")))["pairs"].fetch(pair_id(tree)).values_at("outcome", "code")
  end

  # The agent writes far from the other changes: the second try merges everything. The first one left
  # both replicas as they were, so nothing of it is in the replicas or in the state.
  def test_a_distant_change_of_the_worktree_during_the_merge_is_merged_by_the_second_try
    synchronized(A => lines)
    diverge
    hub = nil

    code, out, err = wt_while("sync") do
      write_file(@tree, A, lines(4 => "worktree\n", 8 => "agent\n"))
      hub = read(@main, A)
    end

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_equal lines(0 => "hub\n"), hub
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(it, A), it }
    assert_empty unison_files(@main, @tree)
    assert_equal ["ok", 0], last_result
    # The first try, the second, and the run for the permissions after a clean merge.
    assert_equal @runs + 3, unison_runs
  end

  # The agent writes next to the change of the hub: a normal conflict, with the version that the agent
  # wrote, the one of the hub and the base. Neither replica changed.
  def test_a_close_change_of_the_worktree_during_the_merge_is_a_normal_conflict
    synchronized(A => lines, B => lines)
    diverge
    late = lines(1 => "agent\n", 4 => "worktree\n")

    code, out, err = wt_while("sync") { write_file(@tree, A, late) }

    assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err], out
    assert_equal [lines(0 => "hub\n"), late], [read(@main, A), read(@tree, A)]
    data = conflict_entries.fetch(conflict_id(A, @tree))

    assert_equal "merge conflict", data["kind"]
    sides = data["snapshots"].last.values_at("hub", "worktree", "base").map { it["sha256"] }

    assert_equal [lines(0 => "hub\n"), late, lines].map { Digest::SHA256.hexdigest(it) }, sides
    assert_empty unison_files(@main, @tree)
  end

  # Without the last look of the helper the hub would already hold the line, and the next merge would
  # bring it back into the worktree.
  def test_a_line_that_the_agent_takes_back_during_the_merge_does_not_come_back
    synchronized(A => lines)
    diverge

    code, out, = wt_while("sync") { write_file(@tree, A, lines(8 => "agent\n")) }

    assert_equal 0, code, out
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 8 => "agent\n"), read(it, A), it }
  end

  def test_a_change_of_the_hub_during_the_merge_is_merged_by_the_second_try
    synchronized(A => lines)
    diverge

    code, out, err = wt_while("sync") { write_file(@main, A, lines(0 => "hub\n", 8 => "agent\n")) }

    assert_equal [0, ""], [code, err], out
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(it, A), it }
    assert_empty unison_files(@main, @tree)
  end

  # The file changes at both tries: 11, with the file in the output, both replicas as their writers
  # left them and the base still there, so that the next wt sync merges everything.
  def test_a_file_that_changes_again_is_11_and_the_next_sync_merges_it
    synchronized(A => lines)
    diverge

    code, out, err = wt_changing(File.join(@tree, A), "sync")

    assert_equal [11, changed_line(A), not_converged(A)], [code, out, err]
    late = "#{lines(4 => "worktree\n")}late\nlate\n"

    assert_equal [lines(0 => "hub\n"), late], [read(@main, A), read(@tree, A)]
    assert_empty unison_files(@main, @tree)
    assert_equal ["changed", 11], last_result
    assert_equal @runs + 2, unison_runs

    assert_equal 0, sync.first
    [@main, @tree].each { assert_equal "#{lines(0 => "hub\n", 4 => "worktree\n")}late\nlate\n", read(it, A), it }
  end

  # --quiet and --json, and the commands that show the last result of the pair.
  def test_the_outcome_changed_in_every_output
    synchronized(A => lines)
    diverge
    file = File.join(@tree, A)

    code, out, err = wt_changing(file, "sync", "--quiet")

    assert_equal [11, changed_line(A), not_converged(A)], [code, out, err]
    code, out, = wt_changing(file, "sync", "--json")
    document = JSON.parse(out)

    assert_equal [11, false, 11], [code, *document.values_at("ok", "code")]
    assert_equal ["changed", [{"path" => A, "reason" => "changed during the synchronization"}]],
      document["pairs"].first.values_at("outcome", "errors")

    code, out, err = wt("status", dir: @main)

    assert_equal [11, "wt: a shared file changed during the last synchronization of a pair: #{AGAIN}\n"], [code, err], out
    assert_match(/^\[LAST\] #{Regexp.escape(@tree)}: \S+ changed$/, out)
    assert_includes out, "[LAST CHANGED] #{@tree}: #{A}: changed during the synchronization\n"
    assert_equal 0, wt("list", dir: @main).first
    assert_match(/last result \S+ changed/, wt("list", dir: @main)[1])
    code, out, = wt("log", dir: @main)

    assert_equal 0, code
    assert_match(/^\[CHANGED\] \S+ #{Regexp.escape(@tree)}: 1 file changed meanwhile$/, out)
    assert_includes out, "  not synchronized: #{A}: changed during the synchronization\n"
  end

  # After the last look of the helper Unison publishes the merge in the hub, finds the change of the
  # worktree and stops with 3 (E66): the second try merges it, and the temporary file of Unison leaves
  # the root of the worktree, where git status would show it.
  def test_a_change_after_the_last_look_is_merged_by_the_second_try
    synchronized("CLAUDE.md" => lines, A => lines, B => "b\n")
    diverge("CLAUDE.md")
    write_file(@main, B, "b of the hub\n")

    code, out, err = wt_while("sync", at: "end", path: "CLAUDE.md") do
      write_file(@tree, "CLAUDE.md", lines(4 => "worktree\n", 8 => "agent\n"))
    end

    assert_equal [0, ""], [code, err], out
    assert_match(/^\[LEFTOVER\] #{Regexp.escape(@tree)}: \.unison\.CLAUDE\.md\.\h{32}\.unison\.tmp moved to /, out)
    [@main, @tree].each do |dir|
      assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(dir, "CLAUDE.md"), dir
      assert_empty git(dir, "status", "--porcelain"), dir
    end
    assert_empty unison_files(@main, @tree)
    # The files that the first try brought are in the history too, although Unison did not count them.
    log = wt("log", dir: @main)[1]

    assert_includes log, "  merged: CLAUDE.md\n"
    assert_includes log, "  updated: #{B}\n"
  end

  # As above, with a conflict at the second try: the temporary file does not stay.
  def test_a_close_change_after_the_last_look_leaves_no_temporary_file
    synchronized("CLAUDE.md" => lines)
    diverge("CLAUDE.md")
    late = lines(1 => "agent\n", 4 => "worktree\n")

    code, out, = wt_while("sync", at: "end", path: "CLAUDE.md") { write_file(@tree, "CLAUDE.md", late) }

    assert_equal 10, code, out
    assert_equal late, read(@tree, "CLAUDE.md")
    assert_equal "merge conflict", conflict_entries.fetch(conflict_id("CLAUDE.md", @tree))["kind"]
    assert_empty unison_files(@main, @tree)
    assert_empty git(@tree, "status", "--porcelain")
  end

  # Both tries end with 3: 11, the version of the agent is where it wrote it, the pair needs no
  # recovery, and the next wt sync leaves no temporary file.
  def test_changes_after_the_last_look_of_both_tries_are_11
    synchronized(A => lines, B => lines)
    diverge

    code, out, err = wt_changing(File.join(@tree, A), "sync", at: "end")

    assert_equal [11, not_converged(A)], [code, err], out
    assert_includes out, changed_line(A)
    assert_equal "#{lines(4 => "worktree\n")}late\nlate\n", read(@tree, A)
    refute_equal 20, sync.first
    assert_empty unison_files(@main, @tree)
  end

  # As above, with a conflict of another file in the same runs, of the merge helper or of Unison itself:
  # 10 wins, the conflict has its entry at once, and an entry that was open stays the same.
  def test_a_conflict_counts_also_when_the_merge_reached_the_hub_alone
    {"merge conflict" => -> { clash(B) },
     "conflicting updates" => -> { File.unlink(File.join(@tree, B)) && write_file(@main, B, lines(0 => "hub\n")) }}.each do |kind, conflict|
      synchronized(A => lines, B => lines)
      conflict.call
      # The second round finds the entry of the first one open.
      ids = Array.new(2) do |round|
        diverge
        code, out, err = wt_changing(File.join(@tree, A), "sync", at: "end")

        assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err], "#{kind}, round #{round}: #{out}"
        assert_includes out, changed_line(A)
        assert_includes out, "[CONFLICT] #{@tree}: #{B} (#{kind})\n  id: #{conflict_id(B, @tree)}\n"
        assert_equal ["conflict", 10], last_result
        write_file(@tree, A, read(@main, A))
        assert_equal 10, sync.first
        conflict_id(B, @tree)
      end

      assert_equal 1, ids.uniq.size, kind
      write_file(@tree, B, read(@main, B))
      assert_equal 0, sync.first
    end
  end

  # Two merges in a row reached the hub alone, and each one is a version more in the backup of Unison: the
  # base is still there, so the next wt sync merges the distant lines (finding 3 of the review of PR #23).
  def test_the_base_outlives_the_two_tries_of_a_command
    synchronized(A => lines)
    diverge
    env = {"WT_TEST_CHANGE_FILE" => File.join(@tree, A), "WT_TEST_CHANGE_AT" => "end", "WT_TEST_CHANGE_LINES" => "8,6"}

    assert_equal 11, run_clean(*paused_command("sync"), dir: @tree, env:).first
    assert_equal lines(4 => "worktree\n", 6 => "late\n", 8 => "late\n"), read(@tree, A)
    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 4 => "worktree\n", 6 => "late\n", 8 => "late\n"), read(it, A), it }
  end

  # A file deleted meanwhile gets no second try: Git may be removing the worktree, and another run
  # would bring its deletions to the hub (decision of the user of 2026-12-23, E52).
  def test_a_file_deleted_during_the_merge_is_20_without_a_second_try
    synchronized(A => lines, B => lines)
    diverge

    code, out, err = wt_while("sync") { File.unlink(File.join(@tree, A)) }

    assert_equal [20, "[ERROR] #{@tree}: #{A}: deleted during the merge; #{AGAIN}\n", "wt: synchronization failed\n"], [code, out, err]
    assert_equal lines(0 => "hub\n"), read(@main, A)
    refute_path_exists File.join(@tree, A)
    assert_equal @runs + 1, unison_runs
    assert_equal 10, sync.first
  end

  # The same when the merge of another file reached the hub alone in that run (finding 1 of the review of
  # PR #23): the change of A does not hide the deletion of B.
  def test_a_file_deleted_while_another_one_changes_is_20_without_a_second_try
    synchronized(A => lines, B => lines)
    [A, B].each { diverge(it) }

    code, out, err = wt_while("sync", path: B, env: {"WT_TEST_CHANGE_FILE" => File.join(@tree, A), "WT_TEST_CHANGE_AT" => "end"}) do
      File.unlink(File.join(@tree, B))
    end

    assert_equal [20, "wt: synchronization failed\n"], [code, err], out
    assert_includes out, changed_line(A)
    assert_includes out, "[ERROR] #{@tree}: #{B}: deleted during the merge; #{AGAIN}\n"
    assert_equal @runs + 1, unison_runs
    assert_equal lines(0 => "hub\n"), read(@main, B)
  end

  # A path that Unison cannot synchronize, in that run too: an error, and no second try.
  def test_an_error_of_another_file_counts_also_when_the_merge_reached_the_hub_alone
    synchronized(A => lines)
    diverge
    File.mkfifo(File.join(@main, "memory/pipe"))

    code, out, = wt_changing(File.join(@tree, A), "sync", at: "end")

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@tree}: memory/pipe: path #{@main}/memory/pipe has unknown file type\n"
    assert_includes out, changed_line(A)
    assert_equal @runs + 1, unison_runs
  end

  # Without a merge: B is copied from the hub to the worktree while the merge of A, a conflict, holds
  # Unison. Its change is found by Unison itself (E67).
  def test_a_change_during_a_plain_copy_gets_a_second_try
    {"source" => [@main, lines(0 => "hub\n", 8 => "agent\n")], "destination" => [@tree, lines(8 => "agent\n")]}.each do |side, (dir, late)|
      synchronized(A => lines, B => lines)
      clash(A)
      write_file(@main, B, lines(0 => "hub\n"))

      code, out, err = wt_while("sync") { write_file(dir, B, late) }

      assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err], "#{side}: #{out}"
      refute_includes out, B, side
      [@main, @tree].each { assert_equal lines(0 => "hub\n", 8 => "agent\n"), read(it, B), "#{side} #{it}" }
      assert_empty unison_files(@main, @tree), side
      write_file(@tree, A, read(@main, A))
      assert_equal 0, sync.first, side
    end
  end

  # The same file changes at both tries and another one is in conflict: 10 wins over 11, and the
  # report names both.
  def test_a_conflict_wins_over_a_file_that_changes_again
    synchronized(A => lines, B => lines)
    clash(A)
    write_file(@main, B, lines(0 => "hub\n"))

    code, out, err = wt_changing(File.join(@main, B), "sync")

    assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err], out
    assert_includes out, changed_line(B)
    assert_includes out, "[CONFLICT] #{@tree}: #{A} (merge conflict)\n  id: #{conflict_id(A, @tree)}\n"
    assert_equal ["conflict", 10], last_result
    assert_equal lines, read(@tree, B)
  end

  def test_a_file_deleted_during_a_plain_copy_is_20_without_a_second_try
    synchronized(A => lines, B => lines)
    clash(A)
    write_file(@main, B, lines(0 => "hub\n"))

    code, out, = wt_while("sync") { File.unlink(File.join(@tree, B)) }

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@tree}: #{B}: Destination updated during synchronization\n"
    assert_equal @runs + 1, unison_runs
    assert_equal lines(0 => "hub\n"), read(@main, B)
  end

  # Unison prints the same internal error when it cannot write in the worktree: still 20, with the
  # message of before, also when another file changed in the same run.
  def test_a_worktree_that_cannot_be_written_is_20_as_before
    synchronized(A => lines, "memory/sub/c.md" => lines)
    diverge("memory/sub/c.md")
    diverge
    locked = File.join(@tree, "memory/sub")

    code, out, err = wt_while("sync", at: "end") do
      write_file(@tree, A, lines(4 => "worktree\n", 8 => "agent\n"))
      File.chmod(0o555, locked)
    end

    assert_equal [20, "[ERROR] #{@tree}: Unison exited with 3: Error: Internal error: New archives are not identical.\n",
      "wt: synchronization failed\n"], [code, out, err]
    assert_equal @runs + 1, unison_runs
    File.chmod(0o755, locked)

    assert_equal 0, sync.first
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(it, A), it }
    assert_empty unison_files(@main, @tree)
  end

  # A new directory copied to the worktree, where one with the same name appears: its temporary copy is
  # a directory, here without the write permission, and leaves the worktree too.
  def test_the_temporary_copy_of_a_directory_leaves_the_worktree
    synchronized(A => lines, "memory/d/1.md" => "1\n")
    FileUtils.rm_r(File.join(@main, "memory/d"))
    assert_equal 0, sync.first
    clash(A)
    write_file(@main, "memory/d/1.md", "1\n")
    File.chmod(0o555, File.join(@main, "memory/d"))

    code, out, = wt_while("sync") do
      write_file(@tree, "memory/d/2.md", "2\n")
      File.chmod(0o755, File.join(@main, "memory/d"))
    end

    assert_equal 10, code, out
    assert_match(/^\[LEFTOVER\] #{Regexp.escape(@tree)}: memory\/\.unison\.d\.\h{32}\.unison\.tmp moved to /, out)
    assert_equal ["1\n", "2\n"], [read(@tree, "memory/d/1.md"), read(@tree, "memory/d/2.md")]
    assert_empty unison_files(@main, @tree)
  end

  # Permissions that changed on one side still reach the other after a merge of the second try.
  def test_the_permissions_follow_the_merge_of_the_second_try
    synchronized(A => lines)
    diverge
    File.chmod(0o600, File.join(@main, A))

    code, out, = wt_while("sync") { write_file(@tree, A, lines(4 => "worktree\n", 8 => "agent\n")) }

    assert_equal 0, code, out
    assert_equal [0o600, 0o600], [@main, @tree].map { File.stat(File.join(it, A)).mode & 0o777 }
  end

  # A clean merge of A, then the run for the permissions finds B changed on both sides, and B changes again
  # during its merge: the merge of B comes after that run, and has one of its own (finding 4 of the
  # review of PR #23).
  def test_the_permissions_follow_a_merge_that_comes_after_the_first_ones
    synchronized(A => lines, B => lines)
    diverge

    code, out, err = wt_while("sync", path: [A, B]) do |path|
      if path == A
        diverge(B)
        File.chmod(0o600, File.join(@tree, B))
      else
        write_file(@tree, B, lines(4 => "worktree\n", 8 => "agent\n"))
      end
    end

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    [@main, @tree].each { assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(it, B), it }
    assert_equal [0o600, 0o600], [@main, @tree].map { File.stat(File.join(it, B)).mode & 0o777 }
  end

  # With --all the pairs after it run, and no other pass: the replicas did not converge.
  def test_sync_all_stops_the_passes
    other = add_worktree(@main, File.join(sandbox, "zeta"), "--detach")
    synchronized(A => lines, B => "b\n")
    diverge
    write_file(@tree, B, "b of the worktree\n")

    code, out, err = wt_changing(File.join(@tree, A), "sync", "--all", dir: @main)

    assert_equal [11, not_converged(A)], [code, err], out
    assert_equal "#{changed_line(A)}[OK] #{other}: synchronization complete\n", out
    assert_equal "b of the worktree\n", read(other, B)
    assert_equal ["ok", 0], last_result(other)
  end

  # wt attach runs the same synchronization, wt remove does not remove the worktree.
  def test_wt_attach_and_wt_remove
    synchronized(A => lines)
    diverge
    file = File.join(@tree, A)

    assert_equal [11, changed_line(A), not_converged(A)], wt_changing(file, "attach", @tree, dir: @main)
    code, out, err = wt_changing(file, "remove", @tree, dir: @main)

    assert_equal [11, changed_line(A)], [code, out]
    assert_match(/\Awt: a shared file changed during the synchronization; /, err)
    assert_path_exists file
  end

  # The hook of Claude Code before git worktree remove: blocked, with what to do and the file.
  def test_the_hook_blocks_a_removal
    synchronized(A => lines)
    diverge
    input = JSON.generate("cwd" => @main, "tool_input" => {"command" => "git worktree remove #{@tree}"})

    code, _, err = run_clean(*paused_command("hook", "pre-tool-use"), dir: @main, input:,
      env: {"WT_TEST_CHANGE_FILE" => File.join(@tree, A), "WT_TEST_CHANGE_AT" => "merge"})

    assert_equal 2, code
    assert_includes err, "a replica changed during the synchronization: run the command again."
    assert_includes err, changed_line(A)
  end

  # Names that are not ASCII or not UTF-8, without a locale, with the variables of a Git hook, from a
  # worktree inside another one of a repository with a submodule.
  def test_the_last_look_of_the_helper_in_a_hostile_environment
    library = create_repo("library")
    git(@main, "-c", "protocol.file.allow=always", "submodule", "add", "-q", library, "vendor")
    git(@main, "commit", "-q", "-m", "submodule")
    @tree = add_worktree(@main, File.join(@tree, "n\xE9sted ñ"), "--detach")
    names = ["memory/caf\xE9 a.md", "memory/ñ NEW;x.md"]
    synchronized(names.to_h { [it, lines] })
    names.each { diverge(it) }
    git_dir = File.join(@main, ".git")
    env = {"GIT_DIR" => git_dir, "GIT_WORK_TREE" => @main, "GIT_INDEX_FILE" => File.join(git_dir, "index")}

    code, out, err = wt_while("sync", path: names.first, env:) do
      write_file(@tree, names.first, lines(4 => "worktree\n", 8 => "agent\n"))
    end

    assert_equal [0, ""], [code, err], out
    assert_equal lines(0 => "hub\n", 4 => "worktree\n", 8 => "agent\n"), read(@main, names.first)
    assert_equal read(@main, names.first), read(@tree, names.first)
    assert_equal lines(0 => "hub\n", 4 => "worktree\n"), read(@tree, names.last)
  end

  # The temporary files that the transfers of wt left, in the shared paths and next to them, leave the
  # replicas; the ones of another program and the one of `wt resolve` stay.
  def test_only_the_temporary_files_of_the_pairs_move
    synchronized(A => lines, "CLAUDE.md" => "c\n")
    hash = Dir.children(pair_dir).grep(/\Aar\h{32}\z/).first.delete_prefix("ar")
    other = "0" * 32
    mine = [".unison.CLAUDE.md.#{hash}.unison.tmp", ".unison.memory.#{hash}.unison.tmp", "memory/.unison.a.md.#{hash}.unison.tmp"]
    foreign = [".unison.CLAUDE.md.#{other}.unison.tmp", ".unison.notes.md.#{hash}.unison.tmp", "memory/.unison.a.md.#{other}.unison.tmp",
      "memory/.unison.wt-0123456789abcdef.unison.tmp"]
    [*mine, *foreign].each { write_file(@tree, it, "half\n") }

    assert_equal mine.sort, wt("status", dir: @tree)[1].scan(/^\[LEFTOVER\] [^:]*: (.*); wt sync moves it$/).flatten.sort
    code, out, = sync

    assert_equal 0, code, out
    assert_equal mine.sort, out.scan(/^\[LEFTOVER\] [^:]*: (.*) moved to /).flatten.sort
    assert_equal foreign.sort, unison_files(@tree).sort
  end
end
