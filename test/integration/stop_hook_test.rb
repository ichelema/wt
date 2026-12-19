# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require "yaml"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# `wt hook stop` as Claude Code runs it at the end of a turn: the JSON of Stop on stdin, the real
# exe/wt, Git and Unison (WT_PLAN.md, sections 9 and 14, E49; ICH-779). Exit 2 stops the turn and
# its stderr reaches the model; exit 0 with one line of JSON on stdout reminds the user only.
class StopHookTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  TIME = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/
  MERGE = "merge conflict"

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

  # T37: a new conflict stops the turn once and reaches the model on stderr; the same conflict
  # still open at the next end of the turn is a reminder for the user, and the turn ends.
  def test_t37_a_new_conflict_stops_the_turn_once_then_only_reminds_the_user
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")

    assert_equal [2, "", lines(*stopped(1), *conflict_lines(tree, id))], stop
    assert_equal [["s", id]], marks
    assert_equal [0, reminder(entries(1, "memory/a.md in .claude/worktrees/w")), ""], stop
    assert_equal [["s", id]], marks
  end

  # More than three entries: the model reads every one, the reminder names three and counts the rest.
  def test_many_entries_stop_once_and_the_reminder_names_three
    tree = tree("w")
    names = %w[a b c d].map { "memory/#{it}.md" }
    names.each { write_file(@main, it, "base\n") }
    registered(@main)
    names.each do |path|
      write_file(@main, path, "hub\n")
      write_file(tree, path, "worktree\n")
    end
    assert_equal 10, wt("sync", "--all", dir: @main).first
    ids = names.map { conflict_id(it) }

    code, out, err = stop

    assert_equal [2, ""], [code, out]
    assert_equal lines(*stopped(4), *names.zip(ids).flat_map { |path, id| conflict_lines(tree, id, path:) }), err
    assert_equal ids.sort, marks.map(&:last).sort
    shown = "memory/a.md in .claude/worktrees/w, memory/b.md in .claude/worktrees/w, memory/c.md in .claude/worktrees/w and 1 more"

    assert_equal [0, reminder(entries(4, shown)), ""], stop
  end

  # The scope is the worktree of the session (decisions of the user of 2026-12-18): a linked
  # worktree only for its own pair, the main worktree for every pair.
  def test_a_session_stops_only_for_the_conflicts_of_its_scope
    first = tree("a")
    second = tree("b")
    conflict(second)
    id = conflict_id("memory/a.md")

    assert_equal [0, "", ""], stop(session: "in-a", cwd: first)
    sub = FileUtils.mkdir_p(File.join(first, "lib")).first

    assert_equal [0, "", ""], stop(session: "in-a", cwd: sub)
    refute_path_exists notified, "nothing to tell, nothing written"
    assert_equal [2, "", lines(*stopped(1), *conflict_lines(second, id))], stop(session: "in-b", cwd: second)
    assert_equal [2, "", lines(*stopped(1), *conflict_lines(second, id))], stop(session: "in-main", cwd: @main)
    assert_equal [["in-b", id], ["in-main", id]], marks
  end

  # The directory of the session: the cwd of the JSON, then CLAUDE_PROJECT_DIR, then the directory
  # of the process (decision of the user of 2026-12-19).
  def test_the_directory_of_the_session_is_the_cwd_then_claude_project_dir_then_the_process
    first = tree("a")
    second = tree("b")
    conflict(second)
    gone = File.join(sandbox, "gone")

    # The cwd wins over CLAUDE_PROJECT_DIR and over the directory of the process.
    assert_equal [0, "", ""], stop(session: "1", cwd: first, dir: second, env: {"CLAUDE_PROJECT_DIR" => second})
    [[{cwd: gone}, first, {"CLAUDE_PROJECT_DIR" => second}],
      [{cwd: ""}, first, {"CLAUDE_PROJECT_DIR" => second}],
      [{cwd: nil}, second, {}],
      [{cwd: gone}, second, {"CLAUDE_PROJECT_DIR" => gone}]].each_with_index do |(input, dir, env), index|
      code, out, err = stop(session: "case #{index}", **input, dir:, env:)

      assert_equal [2, ""], [code, out], input
      assert_includes err, "[CONFLICT] .claude/worktrees/b: memory/a.md (#{MERGE})\n", input
    end
  end

  # T37 for each session: the registry keeps the pairs of session and entry.
  def test_each_session_stops_once_for_the_same_conflict
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")

    assert_equal 2, stop(session: "one").first
    assert_equal 2, stop(session: "two").first
    assert_equal [0, ""], stop(session: "one").values_at(0, 2)
    assert_equal [0, ""], stop(session: "two").values_at(0, 2)
    assert_equal [["one", id], ["two", id]], marks
  end

  # A conflict that closes leaves the registry; the same path in conflict again is a new entry, with
  # a new id, and stops the turn again.
  def test_a_conflict_closed_and_opened_again_stops_again
    tree = tree("w")
    conflict(tree)
    old = conflict_id("memory/a.md")

    assert_equal 2, stop.first
    write_file(tree, "memory/a.md", "hub\n")

    assert_equal [0, "", ""], stop
    assert_equal "resolved", conflict_entries.fetch(old)["status"]
    assert_empty marks
    write_file(@main, "memory/a.md", "hub, again\n")
    write_file(tree, "memory/a.md", "worktree, again\n")

    code, out, err = stop

    assert_equal [2, ""], [code, out]
    new = conflict_id("memory/a.md")

    refute_equal old, new
    assert_includes err, "  id: #{new}\n"
    assert_equal [["s", new]], marks
  end

  # Claude Code sets stop_hook_active after a stop: the answer is the same, from the registry.
  def test_stop_hook_active_changes_nothing
    tree = tree("w")
    conflict(tree)

    assert_equal 2, stop(active: true).first
    assert_equal [0, ""], stop(active: true).values_at(0, 2)
    write_file(@main, "memory/b.md", "base\n")
    assert_equal 10, wt("sync", "--all", dir: @main).first
    write_file(@main, "memory/b.md", "hub\n")
    write_file(tree, "memory/b.md", "worktree\n")
    code, _, err = stop(active: true)

    assert_equal 2, code
    assert_equal lines(*stopped(1), *conflict_lines(tree, conflict_id("memory/b.md"), path: "memory/b.md")), err
  end

  # A stop that the registry cannot keep would come back at every end of the turn: the hook never
  # exits with 2 without its mark, and tells the user (reading approved with the plan, R8).
  def test_a_registry_that_cannot_be_written_never_stops_the_turn
    tree = tree("w")
    conflict(tree)
    FileUtils.mkdir_p(notified)

    2.times do
      code, out, err = stop

      assert_equal [0, ""], [code, err]
      message = system_message(out)

      assert message.start_with?("#{entries(1, "memory/a.md in .claude/worktrees/w")} wt could not tell the model: cannot write #{notified}: "), message
    end
    assert File.directory?(notified)
  end

  # The state directory without write permission: `wt sync --all` itself cannot record its results
  # and exits with 20, before the registry. Never a stop: the error is for the user.
  def test_a_state_directory_that_cannot_be_written_never_stops_the_turn
    tree = tree("w")
    conflict(tree)
    state = File.join(@state, "state")
    File.chmod(0o500, state)

    2.times do
      code, out, err = stop

      assert_equal [0, ""], [code, err]
      message = system_message(out)

      assert message.start_with?("wt: 'wt sync --all' exited with 20 at the end of the turn: cannot write #{state}/"), message
      assert message.end_with?("; run 'wt status'."), message
    end
    refute_path_exists notified
  ensure
    File.chmod(0o700, state) if state
  end

  # 20 is for the user, never for the model (decision of the user of 2026-12-19): a pair in recovery.
  def test_a_pair_in_recovery_reminds_the_user_and_never_stops
    tree = tree("w")
    registered(@main)
    lose_archives(tree)

    2.times do
      assert_equal [0, reminder("wt: 'wt sync --all' exited with 20 at the end of the turn: synchronization failed; run 'wt status'."), ""],
        stop
    end
    refute_path_exists notified
  end

  # A shared path that Git tracks stops `wt sync --all` before the report: the same reminder, with its reason.
  def test_a_tracked_shared_path_reminds_the_user_and_never_stops
    registered(@main)
    branch = add_worktree(@main, File.join(sandbox, "branch"), "-b", "feature")
    write_file(branch, "CLAUDE.md", "rules\n")
    git(branch, "add", "-f", "--", "CLAUDE.md")
    git(branch, "commit", "-q", "-m", "track a shared path")

    code, out, err = stop

    assert_equal [0, ""], [code, err]
    message = system_message(out)

    assert message.start_with?("wt: 'wt sync --all' exited with 20 at the end of the turn: "), message
    assert_includes message, "CLAUDE.md: is tracked by Git in #{branch}"
    assert message.end_with?("; run 'wt status'."), message
    refute_path_exists notified
  end

  # A conflict with an id stops the turn whatever the code (decision of the user of 2026-12-19): an
  # error of another pair in the same run does not hide it.
  def test_a_conflict_stops_the_turn_beside_an_error_of_another_pair
    broken = tree("x")
    tree = tree("y")
    conflict(tree)
    id = conflict_id("memory/a.md")
    lose_archives(broken)

    assert_equal [2, "", lines(*stopped(1, code: 20), *conflict_lines(tree, id))], stop
    assert_equal [0, reminder("#{entries(1, "memory/a.md in .claude/worktrees/y")} wt: 'wt sync --all' exited with 20 at the end " \
                              "of the turn: synchronization failed; run 'wt status'."), ""], stop
  end

  # The lock held by another wt is routine: nothing to say, nothing written (decision of the user
  # of 2026-12-19).
  def test_a_held_lock_says_nothing
    tree = tree("w")
    conflict(tree)
    configure(lock_timeout_seconds: 0)

    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      assert_equal [0, "", ""], stop
    end
    refute_path_exists notified
    assert_equal 2, stop.first, "the same conflict stops the turn once the lock is free"
  end

  # The open entries of a pair without a worktree ([MISSING]) are never told, and their marks leave
  # the registry (decision of the user of 2026-12-19).
  def test_the_entries_of_a_removed_worktree_are_not_told_and_leave_the_registry
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")

    assert_equal 2, stop.first
    git(@main, "worktree", "remove", "--force", tree)

    assert_equal [0, "", ""], stop
    assert_empty marks
    assert_equal [0, "", ""], stop(session: "new")
    assert_equal "open", conflict_entries.fetch(id)["status"]
    assert_includes wt("conflicts", "--all", dir: @main)[1], "[MISSING] .claude/worktrees/w: memory/a.md (#{MERGE})"
  end

  # A worktree with shared files of its own and no pair (D14) stops a session of its scope once,
  # with `wt attach`; its mark leaves the registry when the worktree has a pair (decision of the
  # user of 2026-12-19).
  def test_a_worktree_to_attach_stops_the_turn_once
    other = tree("a")
    registered(@main)
    own = tree("u")
    write_file(own, "memory/x.md", "mine\n")
    key = "attach:#{[own.b].pack("m0")}"
    told = ["[UNREGISTERED] .claude/worktrees/u: its shared files differ from the hub: memory/x.md",
      "  action: wt attach #{Shellwords.escape(own)}"]

    assert_equal [0, "", ""], stop(session: "in-a", cwd: other)
    assert_equal [2, "", lines(*stopped(1), *told)], stop(session: "in-main")
    assert_equal [2, "", lines(*stopped(1), *told)], stop(session: "in-u", cwd: own)
    assert_equal [0, reminder(entries(1, ".claude/worktrees/u to attach", run: "'wt status'")), ""], stop(session: "in-main")
    assert_equal [["in-main", key], ["in-u", key]], marks
    refute_path_exists File.join(@main, "memory/x.md")

    assert_equal 0, wt("attach", own, dir: @main).first
    assert_equal [0, "", ""], stop(session: "in-main")
    assert_empty marks
  end

  # A pair that never saved its archives (registered, then stopped before its first run) leaves its
  # worktree to attach, as wt sync reports it: the mark stays, and the session stops once.
  def test_a_worktree_whose_pair_never_ran_stops_the_turn_once
    registered(@main)
    own = tree("u")
    assert_equal 0, wt("sync", "--all", dir: @main).first
    registry = File.join(@state, "state", "pairs.json")
    data = JSON.parse(File.read(registry))
    data["pairs"].each { it["archives"] = nil }
    File.write(registry, JSON.generate(data))
    write_file(own, "memory/x.md", "mine\n")
    key = "attach:#{[own.b].pack("m0")}"

    assert_equal 2, stop.first
    assert_equal [0, reminder(entries(1, ".claude/worktrees/u to attach", run: "'wt status'")), ""], stop
    assert_equal [0, ""], stop.values_at(0, 2)
    assert_equal [["s", key]], marks
  end

  # More entries than the report holds: an entry that the model does not read is not marked, and the
  # next end of the turn shows it (R12). Every stop shows at least one entry, so the stops end. An
  # entry holds the path of the sandbox, whose length changes with the pid: 60 entries, about 1.4
  # reports, leave the worktree to attach out of the first report and put the rest in the second.
  def test_an_entry_left_out_of_the_report_stops_the_next_turn
    tree = tree("w")
    names = Array.new(60) { |index| format("memory/c%02d.md", index) }
    names.each { write_file(@main, it, "base\n") }
    registered(@main)
    names.each do |path|
      write_file(@main, path, "hub\n")
      write_file(tree, path, "worktree\n")
    end
    assert_equal 10, wt("sync", "--all", dir: @main).first
    own = tree("u")
    write_file(own, "memory/x.md", "mine\n")
    key = "attach:#{[own.b].pack("m0")}"

    code, _, err = stop

    assert_equal 2, code
    refute_includes marks.map(&:last), key
    refute_includes err, "[UNREGISTERED]"
    shown = marks.size

    code, _, err = stop(active: true)

    assert_equal 2, code
    assert_includes err, "[UNREGISTERED] .claude/worktrees/u: its shared files differ from the hub: memory/x.md\n" \
                         "  action: wt attach #{Shellwords.escape(own)}\n"
    assert_equal 61, marks.size, "the first stop marked #{shown}"
    assert_equal 0, stop(active: true).first
  end

  # A worktree that Git lists but that is not usable (its directory removed by hand) is not one to
  # attach, as wt sync skips it: its mark leaves, and a new worktree at the same path stops again.
  def test_the_mark_of_a_worktree_that_is_not_usable_leaves
    registered(@main)
    own = tree("u")
    write_file(own, "memory/x.md", "mine\n")

    assert_equal 2, stop.first
    FileUtils.rm_rf(own)

    assert_equal [0, "", ""], stop
    assert_empty marks
    git(@main, "worktree", "prune")
    tree("u")
    write_file(own, "memory/x.md", "mine again\n")

    assert_equal 2, stop.first
  end

  # A worktree to attach with many files of its own: the line of its paths is cut, and the model
  # still reads the worktree and the wt attach command. A conflict beside it names both commands.
  def test_a_long_list_of_files_to_attach_keeps_the_command
    conflicted = tree("w")
    conflict(conflicted)
    own = tree("u")
    names = Array.new(400) { |index| format("memory/own-%03d.md", index) }
    names.each { write_file(own, it, "mine\n") }

    code, out, err = stop

    assert_equal [2, ""], [code, out]
    assert_includes err, "[UNREGISTERED] .claude/worktrees/u: its shared files differ from the hub: memory/own-000.md, memory/own-001.md"
    assert_match(/\.\.\. \(\d+ more bytes\)\n  action: wt attach #{Regexp.escape(Shellwords.escape(own))}\n/, err)
    shown = "memory/a.md in .claude/worktrees/w, .claude/worktrees/u to attach"

    assert_equal [0, reminder(entries(2, shown, run: "'wt conflicts --all' and 'wt status'")), ""], stop
  end

  # A worktree that Git no longer lists leaves the registry too.
  def test_the_mark_of_a_worktree_to_attach_leaves_when_git_no_longer_lists_it
    registered(@main)
    own = tree("u")
    write_file(own, "memory/x.md", "mine\n")

    assert_equal 2, stop.first
    git(@main, "worktree", "remove", "--force", own)

    assert_equal [0, "", ""], stop
    assert_empty marks
  end

  # Without a session_id the hook cannot keep a mark: it never stops, and reminds the user.
  def test_without_a_session_id_the_hook_never_stops
    tree = tree("w")
    conflict(tree)
    told = reminder(entries(1, "memory/a.md in .claude/worktrees/w"))
    inputs = [stop_input(session: nil), stop_input(session: ""), stop_input(session: 7), "not json", "", "[]"]

    inputs.each { assert_equal [0, told, ""], wt_hook("stop", it, dir: @main), it }
    refute_path_exists notified
  end

  # A registry that is not valid counts as empty, or loses the marks that are not valid: one more
  # stop, then a valid registry (reading approved with the plan, R15).
  def test_a_registry_that_is_not_valid_costs_one_more_stop
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")
    mark = {"session" => "s", "key" => id, "time" => "2026-12-19T00:00:00Z"}
    other = mark.merge("session" => "other")
    broken = [{"session" => "", "key" => id, "time" => "t"}, {"session" => "s", "key" => "c-123", "time" => "t"},
      {"session" => "s", "key" => "attach:", "time" => "t"}, {"session" => "s", "key" => "attach:!!", "time" => "t"},
      {"session" => "s", "key" => id, "time" => 5}, {"session" => "s", "key" => id}, "s", nil]
    contents = {
      "not json" => [],
      "" => [],
      JSON.generate({"version" => 2, "notified" => [mark]}) => [],
      JSON.generate({"version" => 1, "notified" => {"s" => mark}}) => [],
      JSON.generate([mark]) => [],
      JSON.generate({"version" => 1, "notified" => [*broken, other]}) => [["other", id]]
    }

    contents.each do |content, kept|
      write_file(@state, "state/notified.json", content)

      assert_equal 2, stop.first, content
      assert_equal [*kept, ["s", id]], marks, content
      assert_equal [0, ""], stop.values_at(0, 2), content
    end
  end

  # Marks that are not valid leave the file also when the valid ones stay as they are: the hook only
  # reminds the user, and rewrites the registry without them (R15).
  def test_marks_that_are_not_valid_leave_the_registry_without_a_stop
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")
    mark = {"session" => "s", "key" => id, "time" => "2026-12-19T00:00:00Z"}
    write_file(@state, "state/notified.json", JSON.generate({"version" => 1, "notified" => [mark, {"session" => "s"}, "x"]}))

    code, out, err = stop

    assert_equal [0, ""], [code, err]
    assert_includes out, "systemMessage"
    assert_equal({"version" => 1, "notified" => [mark]}, JSON.parse(File.read(File.join(@state, "state/notified.json"))))
  end

  # Two hooks at the same time take turns on the lock: each session stops once, and the registry
  # keeps both marks.
  def test_two_hooks_at_the_same_time_keep_both_marks
    tree = tree("w")
    conflict(tree)
    id = conflict_id("memory/a.md")
    configure(lock_timeout_seconds: 60)
    lock = File.join(@state, "sync.lock")

    results = File.open(lock, File::RDWR) do |file|
      file.flock(File::LOCK_EX)
      started = %w[one two].map do |session|
        stdin, stdout, stderr, process = Open3.popen3(clean_env, *wt_command("hook", "stop"), chdir: @main,
          unsetenv_others: true)
        @processes << process
        stdin.write(stop_input(session:))
        stdin.close
        [stdout, stderr, process]
      end
      started.each { |_, _, process| wait_until { open_by?(process.pid, lock) } }
      file.flock(File::LOCK_UN)
      started.map { |stdout, stderr, process| [process.value.exitstatus, stdout.read, stderr.read] }
    end

    results.each { assert_equal [2, "", lines(*stopped(1), *conflict_lines(tree, id))], it }
    assert_equal [["one", id], ["two", id]], marks.sort
    %w[one two].each { assert_equal [0, ""], stop(session: it).values_at(0, 2) }
  end

  # Without a repository, without wt init, or without any directory of the session there is
  # nothing to say: no output, no write.
  def test_outside_git_without_wt_init_and_without_a_directory_the_hook_does_nothing
    outside = FileUtils.mkdir_p(File.join(sandbox, "outside")).first
    plain = create_repo("plain")
    plain_tree = add_worktree(plain, File.join(sandbox, "plain-tree"), "--detach")
    write_file(plain_tree, "memory/x.md", "x\n")
    before = snapshot

    [outside, plain, plain_tree].each do |dir|
      assert_equal [0, "", ""], stop(cwd: dir, dir:), dir
      assert_equal [0, "", ""], wt_hook("stop", "not json", dir:), dir
    end
    assert_equal before, snapshot
    before = snapshot(@main)

    assert_equal [0, "", ""], in_a_removed_directory(File.join(outside, "gone"), *wt_command("hook", "stop"),
      input: stop_input(cwd: nil))
    assert_equal before, snapshot(@main)
  end

  # A wt that cannot run Git cannot say anything about the shared files: a reminder, never a stop.
  def test_without_git_the_hook_reminds_the_user
    tree = tree("w")
    conflict(tree)
    no_git = FileUtils.mkdir_p(File.join(sandbox, "bin")).first

    code, out, err = stop(env: {"PATH" => no_git})

    assert_equal [0, ""], [code, err]
    assert_equal "wt: 'wt sync --all' exited with 20 at the end of the turn: git: command not found; run 'wt status'.",
      system_message(out)
    refute_path_exists notified
  end

  def test_an_argument_after_the_event_is_a_usage_error
    code, out, err = wt("hook", "stop", "extra", dir: @main)

    assert_equal [64, "", "wt: unexpected argument 'extra'\nUsage: wt hook <session-start|pre-tool-use|stop>\n"], [code, out, err]
  end

  # Hostile environment: every command runs with LC_ALL=C (WtCommand#clean_env); paths that are not
  # ASCII and with spaces travel in the JSON.
  %i[non_ascii space].each do |name|
    define_method(:"test_the_stop_hook_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      conflict(hostile.dir, hostile.main)
      @state = File.join(hostile.main, ".git", "unison")
      id = conflict_id("memory/a.md")

      assert_equal [2, "", lines(*stopped(1, main: hostile.main), *conflict_lines(hostile.dir, id, main: hostile.main))],
        stop(cwd: hostile.dir, dir: sandbox)
      assert_equal [0, reminder(entries(1, "memory/a.md in #{hostile.dir}")), ""], stop(cwd: hostile.dir, dir: sandbox)
    end
  end

  # A name that is not UTF-8 cannot travel in the JSON: the hook runs there without a cwd, and its
  # reminder stays valid JSON with U+FFFD in place of the byte.
  def test_the_stop_hook_in_a_directory_whose_name_is_not_utf8
    hostile = hostile_case(:not_utf8)
    assert_equal 0, wt("init", dir: hostile.main).first
    conflict(hostile.dir, hostile.main)

    code, out, err = stop(cwd: nil, dir: hostile.dir)

    assert_equal [2, ""], [code, out]
    assert_includes err.b, "[CONFLICT] #{hostile.dir.b}: memory/a.md (#{MERGE})\n".b
    code, out, err = stop(cwd: nil, dir: hostile.dir)

    assert_equal [0, ""], [code, err]
    assert_equal 1, out.lines.size
    assert_equal entries(1, "memory/a.md in #{hostile.dir.b.force_encoding(Encoding::UTF_8).scrub}"), system_message(out)
    assert_includes system_message(out), "w\u{FFFD}rk"
  end

  # The directory of the process is gone; the cwd of the JSON still names the worktree.
  def test_the_stop_hook_in_a_removed_directory_uses_the_cwd_of_the_json
    tree = tree("w")
    conflict(tree)

    code, out, err = in_a_removed_directory(File.join(tree, "gone"), *wt_command("hook", "stop"), input: stop_input(cwd: tree))

    assert_equal [2, ""], [code, out]
    assert_equal lines(*stopped(1), *conflict_lines(tree, conflict_id("memory/a.md"))), err
  end

  # Git sets GIT_DIR for a hook or an alias: the hook still reads the repository of its cwd.
  def test_inherited_git_variables_do_not_change_the_repository
    tree = tree("w")
    conflict(tree)
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}
    before = snapshot(other)

    assert_equal [2, "", lines(*stopped(1), *conflict_lines(tree, conflict_id("memory/a.md")))],
      stop(cwd: tree, dir: other, env:)
    assert_equal before, snapshot(other)
  end

  # The scope of a worktree nested in another one is the inner worktree.
  def test_the_stop_hook_in_a_worktree_nested_in_another_worktree
    hostile = hostile_case(:nested_worktree)
    assert_equal 0, wt("init", dir: hostile.main).first
    conflict(hostile.dir, hostile.main)
    outer = File.dirname(hostile.dir)

    assert_equal [0, "", ""], stop(session: "outer", cwd: outer, dir: outer)
    code, out, err = stop(session: "inner", cwd: hostile.dir, dir: hostile.dir)

    assert_equal [2, ""], [code, out]
    assert_includes err, "[CONFLICT] #{hostile.dir}: memory/a.md (#{MERGE})\n"
  end

  # The superproject has wt, its submodule does not: in the submodule there is nothing to say.
  def test_the_stop_hook_in_a_submodule_without_wt_init_does_nothing
    hostile = hostile_case(:submodule)
    assert_equal 0, wt("init", dir: hostile.main).first
    before = snapshot

    assert_equal [0, "", ""], stop(cwd: hostile.dir, dir: hostile.dir)
    assert_equal before, snapshot
  end

  private

  # A linked worktree in the folder of the worktrees of Claude Code, without a pair.
  def tree(name) = add_worktree(@main, File.join(@main, ".claude", "worktrees", name), "--detach")

  # Every worktree of +main+ registered, with memory/a.md.
  def registered(main)
    write_file(main, "memory/a.md", "a\n") unless File.exist?(File.join(main, "memory/a.md"))
    code, out, err = wt("sync", "--all", dir: main)

    assert_equal [0, ""], [code, err], out
  end

  # An open conflict on memory/a.md between the hub of +main+ and +tree+.
  def conflict(tree, main = @main)
    registered(main)
    write_file(main, "memory/a.md", "hub\n")
    write_file(tree, "memory/a.md", "worktree\n")

    assert_equal 10, wt("sync", "--all", dir: main).first
  end

  def configure(**settings)
    config = {"version" => 1, "paths" => Wt::Config::DEFAULT_PATHS}.merge(settings.transform_keys(&:to_s))
    File.write(File.join(@state, "config.yml"), YAML.dump(config))
  end

  # The archives of the pair of +tree+ disappear: the pair needs `wt attach` (recovery).
  def lose_archives(tree)
    id = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp
    pair = File.join(@state, "pairs", id)
    Dir.children(pair).grep(/\Aar\h{32}\z/).each { File.delete(File.join(pair, it)) }
  end

  # The JSON of Stop (section 14, E49 f); nil leaves a field out.
  def stop_input(session: "s", cwd: @main, active: false)
    input = {"session_id" => session, "transcript_path" => File.join(sandbox, "transcript.jsonl"), "cwd" => cwd,
             "hook_event_name" => "Stop", "stop_hook_active" => active, "last_assistant_message" => "Done."}
    JSON.generate(input.compact)
  end

  def stop(session: "s", cwd: @main, active: false, dir: @main, env: {})
    wt_hook("stop", stop_input(session:, cwd:, active:), dir:, env:)
  end

  def lines(*text) = text.map { "#{it}\n" }.join

  # The heading of a stop: +count+ entries, the code of `wt sync --all` and its main worktree.
  def stopped(count, code: 10, main: @main)
    ["wt: the shared files have #{count} open #{(count == 1) ? "entry" : "entries"} that this session was not told " \
     "about ('wt sync --all' exited with #{code} in #{main}).",
      "Next: #{Wt::ClaudeHook::NEXT.fetch(10)} wt stops the turn once for each of them."]
  end

  def conflict_lines(tree, id, main: @main, path: "memory/a.md")
    name = tree.start_with?("#{main}/") ? tree.delete_prefix("#{main}/") : tree
    ["[CONFLICT] #{name}: #{path} (#{MERGE})", "  id: #{id}",
      "  action: wt resolve #{path} --worktree #{Shellwords.escape(tree)} --manual"]
  end

  def entries(count, names, run: "'wt conflicts --all'") = "wt: #{count} open #{(count == 1) ? "entry" : "entries"} in the shared files: #{names}; run #{run}."

  def reminder(text) = "#{JSON.generate("systemMessage" => text)}\n"

  # The text of the one line of JSON on stdout.
  def system_message(out)
    data = JSON.parse(out)

    assert_equal ["systemMessage"], data.keys
    data["systemMessage"]
  end

  def notified = File.join(@state, "state", "notified.json")

  # The [session, key] of every mark, after checking the form of the registry.
  def marks
    data = JSON.parse(File.read(notified))

    assert_equal [1, %w[notified version]], [data["version"], data.keys.sort]
    data["notified"].map do |mark|
      assert_equal %w[key session time], mark.keys.sort
      assert_match TIME, mark["time"]
      [mark["session"], mark["key"]]
    end
  end

  def wait_until(seconds = 20)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      flunk "timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
  end
end
