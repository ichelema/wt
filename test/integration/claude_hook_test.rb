# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require "yaml"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# `wt hook session-start` and `wt hook pre-tool-use` as Claude Code runs them: the JSON of the hook
# on stdin, the real exe/wt, Git and Unison (WT_PLAN.md, sections 9 and 14, E40; ICH-778).
class ClaudeHookTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  EVENTS = %w[pre-tool-use session-start].freeze
  DO_NOT = "Do not remove the worktree in another way (rm, git worktree prune, --force); ask the user if you cannot fix it."
  DELETE_ONLY = "Delete that folder only if the user asks."
  REMOVE_NOW = "To remove a worktree now, run 'wt remove <path>': this hook does not stop it, and it has its own checks. " \
               "A command that only quotes 'git worktree remove' (a commit message, a search) is blocked too: write that " \
               "text in another way."
  CONFLICT_MESSAGE = "unresolved conflict: the conflicting paths were left as they are"
  BACKTRACE = /\.rb:\d+:in /

  # Decisions of the user of 2026-12-18: <root> is the main worktree, <w> the worktree to remove.
  RECOGNIZED = [
    "git worktree remove w",
    'git -C "<root>" worktree remove "<w>"',
    "git -c a=b worktree remove w",
    "git --git-dir=<root>/.git worktree remove w",
    "ls && git worktree remove w",
    "false || git worktree remove w",
    "ls; git worktree remove w",
    "true | git worktree remove w",
    "bash -c 'git worktree remove w'",
    'for w in a b; do git worktree remove "$w"; done',
    "git worktree \\\nremove w",
    %(git "worktree" 'remove' w),
    "/usr/bin/git worktree remove w",
    "git status\nls\ngit worktree remove w",
    # False positives that the user accepted: they start the synchronization too.
    'echo "git worktree remove"',
    'git commit -m "explain why worktree remove needs wt"'
  ].freeze
  # Git refuses the last two.
  NOT_RECOGNIZED = ["git worktree list", "git worktree add x", "ls", "", "git worktree rem w", "git worktree -- remove w"].freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  # T28: Claude Code runs the hook, then the command: the change of the worktree is in the hub
  # before Git deletes the ignored shared files.
  def test_t28_a_removal_synchronizes_the_worktree_before_git_removes_it
    tree = tree("w")
    registered(@main)
    write_file(tree, "CLAUDE.md", "from the worktree\n")
    write_file(tree, "memory/x.md", "x\n")

    assert_equal [0, "", ""], pre_tool_use(%(git -C "#{@main}" worktree remove "#{tree}"))
    git(sandbox, "-C", @main, "worktree", "remove", tree)

    refute_path_exists tree
    assert_equal ["from the worktree\n", "x\n"], %w[CLAUDE.md memory/x.md].map { File.read(File.join(@main, it)) }
  end

  # T28 and T23: a conflict blocks the removal, and the model reads it on stderr.
  def test_t28_a_conflict_blocks_the_removal_and_reaches_the_model
    tree = tree("w")
    conflict(tree)

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{tree}"))

    assert_equal [2, ""], [code, out]
    name = tree.delete_prefix("#{@main}/")
    assert_equal [blocked(10, @main), "Next: #{Wt::ClaudeHook::NEXT.fetch(10)}", DO_NOT,
      "[CONFLICT] #{name}: memory/a.md (merge conflict)", "  id: #{conflict_id("memory/a.md")}",
      "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(tree)} --manual",
      "[PARTIAL] #{name}: other non-conflicting paths synchronized"], err.lines(chomp: true).first(7)
    assert err.lines(chomp: true).last.start_with?(CONFLICT_MESSAGE), err
    assert_includes err, "'wt conflicts' lists the open conflicts"
    assert_equal "worktree\n", File.read(File.join(tree, "memory/a.md"))
  end

  # T23: SessionStart never blocks; with a conflict the report is on stdout, which the model reads.
  def test_t23_session_start_puts_a_conflict_in_the_context_of_the_model
    tree = tree("w")
    conflict(tree)

    code, out, err = session_start

    assert_equal [0, ""], [code, err]
    lines = out.lines(chomp: true)

    assert_equal ["wt: 'wt sync --all' exited with 10 in #{@main} at the start of the session.",
      "Next: #{Wt::ClaudeHook::NEXT.fetch(10)}"], lines.first(2)
    assert_includes lines, "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(tree)} --manual"
    assert lines.last.start_with?(CONFLICT_MESSAGE), out
  end

  def test_session_start_with_a_successful_synchronization_says_nothing
    tree = tree("w")
    registered(@main)
    write_file(tree, "memory/x.md", "x\n")

    assert_equal [0, "", ""], session_start
    assert_equal "x\n", File.read(File.join(@main, "memory/x.md"))
  end

  # D9: a conflict of another worktree blocks the removal too: `wt sync --all` exits with 10.
  def test_d9_an_open_conflict_in_another_worktree_blocks_the_removal
    first = tree("a")
    second = tree("b")
    conflict(second)

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{first}"))

    assert_equal [2, ""], [code, out]
    assert_equal blocked(10, @main), err.lines(chomp: true).first
    assert_includes err, "[CONFLICT] #{second.delete_prefix("#{@main}/")}: memory/a.md (merge conflict)\n"
    assert_path_exists first
  end

  def test_a_held_lock_blocks_the_removal_with_its_next_step
    registered(@main)
    configure(lock_timeout_seconds: 0)

    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      code, out, err = pre_tool_use("git worktree remove w")

      assert_equal [2, ""], [code, out]
      lines = err.lines(chomp: true)

      assert_equal [blocked(11, @main), "Next: #{Wt::ClaudeHook::NEXT.fetch(11)}", DO_NOT], lines.first(3)
      assert_includes lines[1], "another wt command holds the lock"
      assert_match(/\Aanother wt process holds the lock .*sync\.lock/, lines[3])
      assert_equal 4, lines.size, err

      # From a subdirectory the error comes before any report: the line still names the root of
      # the repository, for both events (finding #2 of the review of PR #13).
      sub = File.join(@main, "lib")
      FileUtils.mkdir_p(sub)
      code, out, err = pre_tool_use("git worktree remove w", cwd: sub, dir: sub)

      assert_equal [2, "", blocked(11, @main)], [code, out, err.lines(chomp: true).first]
      code, out, err = wt_hook("session-start", session_input(cwd: sub), dir: sub)

      assert_equal [0, "", "wt: 'wt sync --all' exited with 11 in #{@main} at the start of the session."],
        [code, err, out.lines(chomp: true).first]
    end
  end

  # Archives of a pair that changed: the pair needs `wt attach`, and the message names it.
  def test_a_pair_in_recovery_blocks_the_removal_and_names_wt_attach
    tree = tree("w")
    registered(@main)
    pair = File.join(@state, "pairs", File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp)
    Dir.children(pair).grep(/\Aar\h{32}\z/).each { File.delete(File.join(pair, it)) }

    code, out, err = pre_tool_use("git worktree remove w")

    assert_equal [2, ""], [code, out]
    assert_equal [blocked(20, @main), "Next: #{Wt::ClaudeHook::NEXT.fetch(20)}", DO_NOT], err.lines(chomp: true).first(3)
    assert_includes err, "recovery needed"
    assert_includes err, "'wt attach #{Shellwords.escape(tree)}'"
  end

  # A branch that tracks a shared path stops `wt sync --all` before any write, whichever worktree is
  # removed: the message names the worktree.
  def test_a_branch_that_tracks_a_shared_path_blocks_the_removal
    registered(@main)
    branch = add_worktree(@main, File.join(sandbox, "branch"), "-b", "feature")
    write_file(branch, "CLAUDE.md", "rules\n")
    git(branch, "add", "-f", "--", "CLAUDE.md")
    git(branch, "commit", "-q", "-m", "track a shared path")

    code, out, err = pre_tool_use(%(git worktree remove "#{branch}"))

    assert_equal [2, ""], [code, out]
    lines = err.lines(chomp: true)

    assert_equal [blocked(20, @main), "Next: #{Wt::ClaudeHook::NEXT.fetch(20)}", DO_NOT], lines.first(3)
    assert_includes lines[1], "remove it from the index of that worktree"
    assert_includes err, "CLAUDE.md: is tracked by Git in #{branch}"
  end

  def test_the_forms_of_a_removal_are_recognized
    tree = tree("w")
    conflict(tree)

    RECOGNIZED.each do |form|
      command = form.gsub("<root>", @main).gsub("<w>", tree)
      code, out, err = pre_tool_use(command)

      assert_equal [2, ""], [code, out], command
      assert_equal blocked(10, @main), err.lines(chomp: true).first, command
    end
  end

  def test_other_commands_are_not_a_removal
    tree = tree("w")
    conflict(tree)
    before = snapshot

    NOT_RECOGNIZED.each { assert_equal [0, "", ""], pre_tool_use(it), it }
    assert_equal before, snapshot
  end

  # PreToolUse runs for every Bash command: one that is not a removal does not load the rest of wt.
  def test_a_command_that_is_not_a_removal_does_not_load_the_synchronization
    needs_ruby "a binary loads no file"
    script = "at_exit { puts $LOADED_FEATURES }; load ARGV.shift"
    command = [RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", script, File.join(ROOT, "exe", "wt"), "hook", "pre-tool-use"]

    code, out, err = run_clean(*command, dir: @main, input: bash_input("git worktree list"))

    assert_equal [0, ""], [code, err]
    assert(out.lines(chomp: true).any? { it.end_with?("/wt/claude_hook.rb") }, out)
    refute(out.lines(chomp: true).any? { it.end_with?("/wt/sync.rb") }, out)
    refute(out.lines(chomp: true).any? { it.end_with?("/wt/remove.rb") }, out)
    # A removal loads it: the check above can fail.
    code, out, = run_clean(*command, dir: @main, input: bash_input("git worktree remove w"))

    assert_equal 0, code
    assert(out.lines(chomp: true).any? { it.end_with?("/wt/sync.rb") }, out)
    assert(out.lines(chomp: true).any? { it.end_with?("/wt/remove.rb") }, out)
  end

  # Text that is not JSON: the recognition runs on the whole text, with the escapes of JSON decoded.
  def test_stdin_that_is_not_json_is_searched_as_text
    tree = tree("w")
    conflict(tree)
    truncated = bash_input(%(ls &&\tgit "worktree" \\\nremove w)).delete_suffix("}")
    refute_includes truncated, "\n", "the escapes stay escaped in the text"

    [truncated, "not json: git worktree remove w", %({"command":"git worktree remove w"]})].each do |input|
      code, out, err = wt_hook("pre-tool-use", input, dir: @main)

      assert_equal [2, ""], [code, out], input
      assert_equal blocked(10, @main), err.lines(chomp: true).first, input
    end
    ["not json: git worktree list", "", "\xFF\xFE git worktree add"].each do |input|
      assert_equal [0, "", ""], wt_hook("pre-tool-use", input, dir: @main), input.inspect
    end
  end

  # A valid JSON without tool_input.command is another tool: no synchronization, even with a
  # removal in its text.
  def test_valid_json_without_a_command_is_not_a_removal
    tree = tree("w")
    conflict(tree)
    inputs = [{"tool_name" => "Write", "tool_input" => {"file_path" => "x", "content" => "git worktree remove w"}},
      {"tool_name" => "Bash", "tool_input" => "git worktree remove w"},
      {"tool_name" => "Bash", "tool_input" => {"command" => ["git worktree remove w"]}},
      ["git worktree remove w"], "git worktree remove w", nil]

    inputs.each { assert_equal [0, "", ""], wt_hook("pre-tool-use", JSON.generate(it), dir: @main), it.inspect }
  end

  # The cwd of the JSON, then CLAUDE_PROJECT_DIR, then the directory of the process.
  def test_the_repository_is_the_one_of_the_session
    tree = tree("w")
    registered(@main)
    outside = FileUtils.mkdir_p(File.join(sandbox, "outside")).first
    file = write_file(sandbox, "file")
    gone = File.join(sandbox, "gone")
    cases = [
      [{cwd: tree}, outside, {}],
      [{cwd: gone}, outside, {"CLAUDE_PROJECT_DIR" => @main}],
      [{cwd: ""}, outside, {"CLAUDE_PROJECT_DIR" => tree}],
      [{cwd: file}, outside, {"CLAUDE_PROJECT_DIR" => @main}],
      [{cwd: nil}, tree, {}],
      [{cwd: gone}, @main, {"CLAUDE_PROJECT_DIR" => gone}]
    ]

    cases.each do |input, dir, env|
      EVENTS.each do |event|
        assert_synchronizes(event, @main, tree, hook_input(event, **input), dir:, env:)
      end
    end
    # The cwd wins over CLAUDE_PROJECT_DIR and the directory of the process.
    assert_synchronizes("pre-tool-use", @main, tree, bash_input("git worktree remove w", cwd: tree), dir: outside,
      env: {"CLAUDE_PROJECT_DIR" => outside})
  end

  # Without a repository, or without wt init, there is nothing to protect: no output, no write.
  def test_outside_git_and_without_wt_init_the_hooks_do_nothing
    outside = FileUtils.mkdir_p(File.join(sandbox, "outside")).first
    plain = create_repo("plain")
    plain_tree = add_worktree(plain, File.join(sandbox, "plain-tree"), "--detach")
    write_file(plain_tree, "memory/x.md", "x\n")
    before = snapshot

    [outside, plain, plain_tree].each do |dir|
      assert_equal [0, "", ""], wt_hook("pre-tool-use", bash_input("git worktree remove w", cwd: dir), dir:), dir
      assert_equal [0, "", ""], wt_hook("session-start", session_input(cwd: dir), dir:), dir
      assert_equal [0, "", ""], wt_hook("pre-tool-use", "not json: git worktree remove w", dir:), dir
    end
    assert_equal before, snapshot
  end

  # Fail-closed: after a removal is recognized, a wt that cannot synchronize blocks it.
  def test_a_removal_that_wt_cannot_synchronize_is_blocked
    no_git = FileUtils.mkdir_p(File.join(sandbox, "bin")).first

    code, out, err = pre_tool_use("git worktree remove w", env: {"PATH" => no_git})

    assert_equal [2, ""], [code, out]
    assert_match(/\Awt: blocked this command: wt could not synchronize the shared files before 'git worktree remove': .*git/, err)
    assert_equal "Next: run 'wt sync --all' and read its output; ask the user if you cannot fix it.\n", err.lines.last
    assert_equal 2, err.lines.size
    assert_equal [0, "", ""], pre_tool_use("git worktree list", env: {"PATH" => no_git})
  end

  # No cwd, no CLAUDE_PROJECT_DIR and a directory of the process that is gone: no repository to
  # look at, and the removal is blocked; SessionStart only reports it.
  def test_without_any_directory_of_the_session_the_removal_is_blocked
    gone = File.join(sandbox, "gone")

    code, out, err = hook_in_a_removed_directory(gone, "pre-tool-use", bash_input("git worktree remove w", cwd: nil))

    assert_equal [2, ""], [code, out]
    assert_equal "wt: blocked this command: wt could not synchronize the shared files before 'git worktree remove': " \
                 "cannot find the directory of the session\n", err.lines.first
    code, out, err = hook_in_a_removed_directory(gone, "session-start", session_input(cwd: nil))

    assert_equal [0, ""], [code, err]
    assert_equal ["wt: the session-start hook could not synchronize the shared files: cannot find the directory of the session",
      "Next: run 'wt sync --all' and read its output."], out.lines(chomp: true)
  end

  def test_session_start_reports_an_error_on_stdout_and_exits_with_0
    no_git = FileUtils.mkdir_p(File.join(sandbox, "bin")).first

    code, out, err = session_start(env: {"PATH" => no_git})

    assert_equal [0, ""], [code, err]
    lines = out.lines(chomp: true)

    assert_match(/\Awt: the session-start hook could not synchronize the shared files: .*git/, lines.first)
    assert_equal ["Next: run 'wt sync --all' and read its output."], lines.drop(1)
  end

  # A text that is not JSON carries no cwd: SessionStart synchronizes the directory of the process.
  def test_session_start_with_stdin_that_is_not_json_uses_the_directory_of_the_process
    tree = tree("w")
    registered(@main)

    assert_synchronizes("session-start", @main, tree, "not json", dir: tree)
    assert_synchronizes("session-start", @main, tree, "", dir: @main)
  end

  def test_an_unknown_or_missing_event_is_a_usage_error
    usage = "Usage: wt hook <session-start|pre-tool-use|stop>\n"

    assert_equal [64, "", "wt: unknown hook event 'session-end'\n#{usage}"], wt("hook", "session-end", dir: @main)
    assert_equal [64, "", "wt: missing hook event\n#{usage}"], wt("hook", dir: @main)
    code, out, err = wt("hook", "pre-tool-use", "extra", dir: @main)

    assert_equal [64, ""], [code, out]
    assert err.end_with?(usage), err
  end

  # Hostile environment: paths that are not ASCII and with spaces travel in the JSON.
  %i[non_ascii space].each do |name|
    define_method(:"test_the_hooks_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      registered(hostile.main)

      assert_synchronizes("pre-tool-use", hostile.main, hostile.dir,
        bash_input(%(git worktree remove "#{hostile.dir}"), cwd: hostile.dir), dir: sandbox)
      assert_synchronizes("session-start", hostile.main, hostile.dir, session_input(cwd: hostile.main), dir: sandbox)
      conflict(hostile.dir, hostile.main)
      code, out, err = pre_tool_use("git worktree remove w", cwd: hostile.dir, dir: sandbox)

      assert_equal [2, ""], [code, out]
      assert_equal blocked(10, hostile.main), err.lines(chomp: true).first
      assert_includes err, "--worktree #{Shellwords.escape(hostile.dir)} --manual\n"
    end
  end

  # A name that is not UTF-8 cannot travel in the JSON: the hooks run there without a cwd.
  def test_the_hooks_in_a_directory_whose_name_is_not_utf8
    hostile = hostile_case(:not_utf8)
    assert_equal 0, wt("init", dir: hostile.main).first
    registered(hostile.main)

    assert_synchronizes("pre-tool-use", hostile.main, hostile.dir, bash_input("git worktree remove w", cwd: nil),
      dir: hostile.dir)
    assert_synchronizes("session-start", hostile.main, hostile.dir, session_input(cwd: nil), dir: hostile.dir)
    conflict(hostile.dir, hostile.main)
    code, out, err = wt_hook("pre-tool-use", bash_input("git worktree remove w", cwd: nil), dir: hostile.dir)

    assert_equal [2, ""], [code, out]
    assert_equal blocked(10, hostile.main).b, err.b.lines(chomp: true).first
    code, out, err = wt_hook("session-start", session_input(cwd: nil), dir: hostile.dir)

    assert_equal [0, ""], [code, err]
    assert_includes out.b, "[CONFLICT] #{hostile.dir.b}: memory/a.md".b
  end

  # The directory of the process is gone; the cwd of the JSON still names the repository.
  def test_the_hooks_in_a_removed_directory_use_the_cwd_of_the_json
    tree = tree("w")
    registered(@main)
    gone = File.join(tree, "gone")

    EVENTS.each_with_index do |event, index|
      write_file(tree, "memory/gone.md", "#{index}\n")

      assert_equal [0, "", ""], hook_in_a_removed_directory(gone, event, hook_input(event, cwd: tree)), event
      assert_equal "#{index}\n", File.read(File.join(@main, "memory/gone.md")), event
    end
  end

  # Git sets GIT_DIR for a hook or an alias: the hook still synchronizes the repository of its cwd.
  def test_inherited_git_variables_do_not_change_the_repository
    tree = tree("w")
    registered(@main)
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}
    before = snapshot(other)

    EVENTS.each do |event|
      assert_synchronizes(event, @main, tree, hook_input(event, cwd: tree), dir: other, env:)
    end
    assert_equal before, snapshot(other)
  end

  def test_the_hooks_in_a_worktree_nested_in_another_worktree
    hostile = hostile_case(:nested_worktree)
    assert_equal 0, wt("init", dir: hostile.main).first
    registered(hostile.main)
    outer = File.dirname(hostile.dir)

    assert_synchronizes("session-start", hostile.main, hostile.dir, session_input(cwd: hostile.dir), dir: hostile.dir)

    write_file(hostile.dir, "memory/session.md", "change\n")
    code, out, err = pre_tool_use("git worktree remove w", cwd: hostile.dir, dir: hostile.dir)

    assert_equal [2, ""], [code, out]
    assert_equal "change\n", File.read(File.join(hostile.main, "memory/session.md"))
    assert_includes err, "the worktree #{hostile.dir} is inside the worktree #{outer}"
    assert_includes err, "Next: run 'wt remove #{hostile.dir}' first."
  end

  # ICH-791: the case of the issue, with `git worktree remove` of the moved outer worktree. The sync
  # runs first and brings the change of the worktree to the hub, then the visit finds the inner
  # worktree at the old path of Git: the removal is blocked and the file that only the inner
  # worktree holds stays.
  def test_a_moved_outer_worktree_with_a_worktree_inside_is_blocked_and_the_sync_runs
    ignore_inner
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    attach(outer)
    attach(inner)
    write_file(inner, "memory/only-inner.md", "only inner\n")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    attach(moved)
    moved_inner = File.join(moved, "inner")
    write_file(moved, "memory/a.md", "a, changed\n")

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{moved}"))

    assert_equal [2, ""], [code, out]
    assert_includes err, "the worktree #{moved_inner} is inside the worktree #{moved}"
    assert_includes err, "Git does not list it at this path."
    assert_includes err, "Next: run 'git worktree repair #{moved_inner}', then 'wt attach #{moved_inner}' and " \
                         "'wt remove #{moved_inner}'."
    assert_includes err, DO_NOT
    assert_equal "only inner\n", File.read(File.join(moved_inner, "memory/only-inner.md"))
    assert_equal "a, changed\n", File.read(File.join(@main, "memory/a.md"))
  end

  # ICH-791: an inner worktree that Git lists at the path where it is (ignored in the outer one):
  # the block names `wt remove <inner>`, and after that removal the hook lets the command run.
  def test_an_inner_worktree_listed_at_its_path_is_removed_with_wt_remove
    ignore_inner
    outer = add_worktree(@main, File.join(sandbox, "a"), "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    other = add_worktree(@main, File.join(sandbox, "c"), "--detach")

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{other}"))

    assert_equal [2, ""], [code, out]
    assert_includes err, "the worktree #{inner} is inside the worktree #{outer}"
    assert_includes err, "Next: run 'wt remove #{inner}' first."
    refute_includes err, "Git does not list it at this path."

    code, out, err = wt("remove", inner, dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [0, "", ""], pre_tool_use(%(git -C "#{@main}" worktree remove "#{other}"))
  end

  # ICH-791: a directory of <common dir>/worktrees without its gitdir file, which Git lists nowhere:
  # the message does not claim another path, and 'git worktree repair <inner>' is still the way out
  # (finding 2 of the review of PR #17).
  def test_an_inner_worktree_that_git_lists_nowhere_is_not_said_to_be_elsewhere
    File.write(File.join(@main, ".git", "info", "exclude"), "/fake/\n", mode: "a")
    outer = add_worktree(@main, File.join(sandbox, "outer"), "--detach")
    admin = FileUtils.mkdir_p(File.join(@main, ".git", "worktrees", "fake")).first
    inner = FileUtils.mkdir_p(File.join(outer, "fake")).first
    File.write(File.join(inner, ".git"), "gitdir: #{admin}\n")
    refute_includes git(@main, "worktree", "list", "--porcelain"), inner

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{outer}"))

    assert_equal [2, ""], [code, out]
    assert_includes err, "the worktree #{inner} is inside the worktree #{outer}"
    assert_includes err, "Git does not list it at this path."
    refute_includes err, "another path"
    assert_includes err, "Next: run 'git worktree repair #{inner}', then 'wt attach #{inner}' and 'wt remove #{inner}'."
  end

  # ICH-791: an inner worktree whose Git directory was pruned: its .git points to a directory that
  # does not exist.
  def test_a_pruned_worktree_inside_a_moved_worktree_is_blocked_as_dangling
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    add_worktree(@main, File.join(outer, "inner"), "--detach")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    git(@main, "worktree", "prune")
    moved_inner = File.join(moved, "inner")
    write_file(moved_inner, "memory/only-inner.md", "only inner\n")

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{moved}"))

    assert_equal [2, ""], [code, out]
    assert err.start_with?("wt: blocked this command: wt cannot tell whether #{moved_inner}, inside the worktree #{moved}, " \
                           "is a worktree of this repository: its .git points to "), err
    assert_includes err, ", which does not exist; 'git worktree remove' of #{moved} would delete it with its files.\n"
    assert_includes err, "Next: move #{moved_inner} out of #{moved}. #{DELETE_ONLY} #{REMOVE_NOW}\n"
    assert_equal "only inner\n", File.read(File.join(moved_inner, "memory/only-inner.md"))
  end

  # ICH-791: a directory that wt cannot read inside a linked worktree may hold a worktree.
  def test_an_unreadable_directory_inside_a_linked_worktree_blocks_the_removal
    tree = add_worktree(@main, File.join(sandbox, "w"), "--detach")
    locked = FileUtils.mkdir_p(File.join(tree, "locked")).first
    File.chmod(0o000, locked)

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{tree}"))

    assert_equal [2, ""], [code, out]
    assert err.start_with?("wt: blocked this command: wt cannot read #{locked} inside the worktree #{tree}: "), err
    assert_includes err, "; it may hold a worktree that 'git worktree remove' of #{tree} would delete.\n"
    assert_includes err, "Next: run the command again if a program was changing that folder; otherwise make it readable."
    assert_equal [0, "", ""], pre_tool_use("ls")
    assert_equal [0, "", ""], session_start
  ensure
    File.chmod(0o700, locked) if locked && File.exist?(locked)
  end

  # ICH-791: the main worktree inside a linked worktree: its .git is a directory, which the visit
  # does not see; Git would delete the whole repository with the outer worktree.
  def test_the_main_worktree_inside_a_linked_worktree_blocks_the_removal
    outer = add_worktree(@main, File.join(sandbox, "outer"), "--detach")
    main = File.join(outer, "hub")
    File.rename(@main, main)
    git(main, "worktree", "repair", outer)
    File.write(File.join(main, ".git", "info", "exclude"), "/hub/\n", mode: "a")
    @main = main
    attach(outer)
    assert_equal 0, wt("sync", "--all", dir: main).first

    code, out, err = pre_tool_use(%(git -C "#{main}" worktree remove "#{outer}"), cwd: main, dir: main)

    assert_equal [2, ""], [code, out]
    assert_equal ["wt: blocked this command: the main worktree #{main} is inside the worktree #{outer}, and " \
                  "'git worktree remove' of #{outer} would delete the whole repository.",
      "Next: move the main worktree out of #{outer}, then run 'git worktree repair'. #{REMOVE_NOW}", DO_NOT],
      err.lines(chomp: true)
    assert File.directory?(File.join(main, ".git"))
  end

  # ICH-791: an inner worktree that Git lists but whose directory was deleted does not block the
  # removal.
  def test_a_listed_inner_worktree_deleted_with_rm_does_not_block
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    FileUtils.rm_rf(inner)

    assert_equal [0, "", ""], pre_tool_use(%(git -C "#{@main}" worktree remove "#{outer}"))
  end

  # ICH-791: a plain folder at a prunable path is not a usable worktree, so the visit does not look
  # inside it.
  def test_a_plain_folder_at_a_prunable_path_is_not_visited
    gone = add_worktree(@main, File.join(sandbox, "gone"), "--detach")
    FileUtils.rm_rf(gone)
    plain = FileUtils.mkdir_p(gone).first
    locked = FileUtils.mkdir_p(File.join(plain, "locked")).first
    File.chmod(0o000, locked)
    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")

    assert_equal [0, "", ""], pre_tool_use(%(git -C "#{@main}" worktree remove "#{other}"))
  ensure
    File.chmod(0o700, locked) if locked && File.exist?(locked)
  end

  # ICH-791: a non-ASCII outer path, an inner worktree with a name that is not UTF-8, LC_ALL=C and
  # inherited Git variables: the block keeps the bytes and has no backtrace.
  def test_a_moved_worktree_with_a_non_ascii_path_and_a_non_utf8_inner_under_lc_all_c_is_blocked
    main = create_repo("main ñ")
    assert_equal 0, wt("init", dir: main).first
    @main = main
    outer = add_worktree(main, File.join(sandbox, "outer ñ"), "-b", "outer")
    inner_name = "in\xE9".b
    inner = add_worktree(main, File.join(outer.b, inner_name), "--detach")
    write_file(inner, "memory/only-inner.md", "only inner\n")
    moved = File.join(sandbox, "outer2 ñ")
    git(main, "worktree", "move", outer, moved)
    other = create_repo("other")
    add_worktree(other, File.join(sandbox, "other-tree"), "--detach")
    before_other = snapshot(other)
    moved_inner = File.join(moved.b, inner_name)

    code, out, err = pre_tool_use(%(git -C "#{main}" worktree remove "#{moved}"), cwd: main, dir: main,
      env: {"LC_ALL" => "C", "GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})

    refute_match BACKTRACE, err.b
    assert_equal [2, ""], [code, out]
    assert_includes err.b, "the worktree ".b + moved_inner + " is inside the worktree ".b + moved.b
    assert_includes err.b, "Git does not list it at this path.".b
    assert_includes err.b, "git worktree repair ".b + moved_inner
    assert_equal "only inner\n", File.read(File.join(moved_inner, "memory/only-inner.md"))
    assert_equal before_other, snapshot(other)
  end

  # ICH-791: a submodule inside a linked worktree points to the modules of the worktree, not to a
  # worktree of this repository.
  def test_a_submodule_inside_a_linked_worktree_does_not_block_the_removal
    tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    library = create_repo("library")
    git(tree, "-c", "protocol.file.allow=always", "submodule", "add", "-q", library, "sub")
    assert_match(%r{/\.git/worktrees/[^/]+/modules/sub\s*\z}, File.read(File.join(tree, "sub", ".git")))

    assert_equal [0, "", ""], pre_tool_use(%(git -C "#{@main}" worktree remove "#{tree}"))
  end

  # ICH-791: an error of the search after a successful synchronization blocks the removal with its
  # own message. A Git that fails after Unison leaves the search without the list of worktrees.
  def test_an_error_of_the_search_after_the_sync_blocks_the_removal
    tree = tree("w")
    registered(@main)
    bin = FileUtils.mkdir_p(File.join(sandbox, "bin")).first
    flag = File.join(sandbox, "synced")
    File.write(File.join(bin, "unison"), <<~SH, perm: 0o755)
      #!/bin/sh
      #{Shellwords.escape(find_program("unison"))} "$@"
      status=$?
      : > #{Shellwords.escape(flag)}
      exit $status
    SH
    File.write(File.join(bin, "git"), <<~SH, perm: 0o755)
      #!/bin/sh
      if [ -e #{Shellwords.escape(flag)} ]; then
        echo "git failed on purpose" >&2
        exit 1
      fi
      exec #{Shellwords.escape(find_program("git"))} "$@"
    SH
    path = [bin, clean_path].join(File::PATH_SEPARATOR)
    write_file(tree, "memory/x.md", "x\n")

    code, out, err = pre_tool_use(%(git -C "#{@main}" worktree remove "#{tree}"), env: {"PATH" => path})

    assert_equal [2, ""], [code, out]
    assert err.start_with?("wt: blocked this command: wt could not look for a worktree inside another before " \
                           "'git worktree remove': "), err
    assert_includes err, "git failed on purpose"
    assert err.end_with?("Next: run the command again; ask the user if it fails again.\n"), err
    refute_includes err, "wt could not synchronize"
    refute_includes err, "exited with 20"
    assert_equal "x\n", File.read(File.join(@main, "memory/x.md"))
  end

  # The superproject has wt, its submodule does not: in the submodule there is nothing to protect.
  def test_the_hooks_in_a_submodule_without_wt_init_do_nothing
    hostile = hostile_case(:submodule)
    assert_equal 0, wt("init", dir: hostile.main).first
    before = snapshot

    EVENTS.each do |event|
      assert_equal [0, "", ""], wt_hook(event, hook_input(event, cwd: hostile.dir), dir: hostile.dir), event
    end
    assert_equal before, snapshot
  end

  private

  # A linked worktree in the folder of the worktrees of Claude Code, without a pair.
  def tree(name) = add_worktree(@main, File.join(@main, ".claude", "worktrees", name), "--detach")

  # Writes memory/a.md in the hub and registers +tree+ with a pair.
  def attach(tree, main = @main)
    write_file(main, "memory/a.md", "a\n") unless File.exist?(File.join(main, "memory/a.md"))
    code, out, err = wt("attach", tree, dir: main)

    assert_equal [0, ""], [code, err], out
  end

  # Ignores a worktree named inner in the outer one: Git then deletes it with the outer one.
  def ignore_inner
    File.write(File.join(@main, ".git", "info", "exclude"), "/inner/\n", mode: "a")
  end

  # Every worktree of +main+ registered, with memory/a.md.
  def registered(main)
    write_file(main, "memory/a.md", "a\n")
    code, out, err = wt("sync", "--all", dir: main)

    assert_equal [0, ""], [code, err], out
  end

  # An open conflict on memory/a.md between the hub of +main+ and +tree+.
  def conflict(tree, main = @main)
    registered(main) unless File.exist?(File.join(main, "memory/a.md"))
    write_file(main, "memory/a.md", "hub\n")
    write_file(tree, "memory/a.md", "worktree\n")

    assert_equal 10, wt("sync", "--all", dir: main).first
  end

  def configure(**settings)
    config = {"version" => 1, "paths" => Wt::Config::DEFAULT_PATHS}.merge(settings.transform_keys(&:to_s))
    File.write(File.join(@state, "config.yml"), YAML.dump(config))
  end

  def blocked(code, root)
    "wt: blocked this command: 'wt sync --all' exited with #{code} in #{root}, and 'git worktree remove' would " \
      "delete the shared files that are not synchronized."
  end

  # The JSON of a PreToolUse hook on Bash; nil leaves the cwd out.
  def bash_input(command, cwd: @main)
    input = {"session_id" => "s", "hook_event_name" => "PreToolUse", "tool_name" => "Bash",
             "tool_input" => {"command" => command, "description" => "a command"}, "cwd" => cwd}
    JSON.generate(input.compact)
  end

  def session_input(cwd: @main)
    JSON.generate({"session_id" => "s", "hook_event_name" => "SessionStart", "source" => "startup", "cwd" => cwd}.compact)
  end

  def hook_input(event, cwd:)
    (event == "pre-tool-use") ? bash_input("git worktree remove w", cwd:) : session_input(cwd:)
  end

  def pre_tool_use(command, cwd: @main, dir: @main, env: {}) = wt_hook("pre-tool-use", bash_input(command, cwd:), dir:, env:)

  def session_start(dir: @main, env: {}) = wt_hook("session-start", session_input, dir:, env:)

  # A change in +tree+ that the hook brings to the hub of +main+, with exit 0 and no output.
  def assert_synchronizes(event, main, tree, input, dir:, env: {})
    @changes = (@changes || 0) + 1
    write_file(tree, "memory/session.md", "#{@changes}\n")

    assert_equal [0, "", ""], wt_hook(event, input, dir:, env:), "#{event} #{input}"
    assert_equal "#{@changes}\n", File.read(File.join(main, "memory/session.md")), "#{event} #{input}"
  end

  # The shell enters +dir+, removes it, then becomes `wt hook <event>` with +input+ on stdin.
  def hook_in_a_removed_directory(dir, event, input) = in_a_removed_directory(dir, *wt_command("hook", event), input:)
end
