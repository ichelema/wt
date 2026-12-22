# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# `wt track` and `wt untrack` (ICH-803; WT_PLAN.md, sections 3 and 4) with real Git worktrees and the real
# Unison. What the first synchronization of a path that comes back does is in returning_paths_test.rb.
class TrackTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /
  COMMANDS = %w[track untrack].freeze
  CONFIG = "# mine\nversion: 1\npaths:\n  - CLAUDE.md # the instructions\n  - memory\nmax_passes: 4 # few\n"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
    @config = File.join(@state, "config.yml")
    @exclude = File.join(@main, ".git", "info", "exclude")
    File.write(@config, CONFIG)
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(@main, ".claude", "worktrees", "tree"), "-b", "tree")
    write_file(@main, "memory/m.md", "m\n")
    sync
  end

  def sync(*args, dir: @main, code: 0)
    status, out, err = wt("sync", *args, dir:)

    assert_equal code, status, out + err
    out + err
  end

  def run_wt(*args, dir: @main, code: 0)
    status, out, err = wt(*args, dir:)

    assert_equal code, status, out + err
    out + err
  end

  # What a refused command must leave as it was: the two files, the state and the index of Git.
  def unchanged
    before = snapshot(@main).except(".git/unison", ".git/unison/sync.lock")
    yield

    assert_equal before, snapshot(@main).except(".git/unison", ".git/unison/sync.lock")
  end

  def config = File.read(@config)

  def block = File.read(@exclude)[/^# BEGIN wt-sync.*?\n(.*)^# END wt-sync/m, 1]

  # docs/a.md and docs/b.md shared with the tree.
  def share_docs
    write_file(@main, "docs/a.md", "a\n")
    write_file(@main, "docs/b.md", "b\n")
    run_wt("track", "docs")
    sync
  end

  def conflict(file = "docs/a.md")
    write_file(@main, file, "hub\n")
    write_file(@tree, file, "tree\n")
    sync(code: 10)
  end

  def test_track_a_directory_a_file_and_a_path_that_does_not_exist_yet
    write_file(@main, "docs/a.md", "a\n")

    assert_equal [0, "Added docs to the shared paths in #{@config}\nRun 'wt sync --all' to bring it to every worktree\n", ""],
      wt("track", "./docs/", dir: @tree)
    run_wt("track", "NOTES.md", dir: File.join(@main, "docs"))
    run_wt("track", "later")

    assert_equal CONFIG.sub("  - memory\n", "  - memory\n  - docs\n  - NOTES.md\n  - later\n"), config
    assert_equal "/CLAUDE.md\n/memory\n/docs\n/NOTES.md\n/later\n", block
    run_wt("doctor")

    refute_path_exists File.join(@tree, "docs")
    sync

    assert_equal "a\n", File.read(File.join(@tree, "docs/a.md"))
    assert_empty git(@main, "status", "--porcelain", "--", "docs", "NOTES.md")
    assert_empty git(@main, "ls-files")
  end

  def test_track_two_different_versions
    write_file(@main, "docs/a.md", "hub\n")
    write_file(@tree, "docs/a.md", "tree\n")
    write_file(@tree, "docs/b.md", "b\n")
    run_wt("track", "docs")

    assert_match(/^\[CONFLICT\] .*: docs\/a\.md \(no common base\)$/, sync(code: 10))
    assert_equal "b\n", File.read(File.join(@main, "docs/b.md"))
  end

  def test_track_a_path_that_is_shared_already
    unchanged do
      assert_equal "memory is already a shared path\n", run_wt("track", "memory/")
      assert_equal "memory/sub is already shared: it is inside memory\n", run_wt("track", "memory/sub")
    end
    # Added by hand: nothing is written, and wt says what is missing.
    File.write(@config, CONFIG.sub("  - memory\n", "  - memory\n  - docs\n"))
    unchanged do
      assert_equal "docs is already a shared path\nThe lines of wt in #{@exclude} are not up to date: run 'wt init'\n", run_wt("track", "docs")
    end
  end

  def test_track_a_path_that_contains_shared_paths
    run_wt("track", ".claude/skills")
    run_wt("track", ".claude/rules")

    assert_includes run_wt("track", ".claude", code: 20), ".claude: contains the worktree .claude/worktrees/tree\n"
    run_wt("track", "docs/a")
    run_wt("track", "docs/b")

    assert_includes run_wt("track", "docs"), "It takes the place of docs/a, docs/b\n"
    assert_equal "/CLAUDE.md\n/memory\n/.claude/skills\n/.claude/rules\n/docs\n", block
    assert_equal "CLAUDE.md\nmemory\n.claude/skills\n.claude/rules\ndocs\n", run_wt("tracked")
  end

  def test_track_refuses_what_a_synchronization_would_refuse
    commit_file(@main, "src/app.rb", "x\n")
    commit_file(@tree, "only/in/tree.md", "x\n")
    File.symlink("memory", File.join(@main, "link"))
    write_file(@main, "nested/inner/x", "x\n")
    git(sandbox, "init", "-q", File.join(@main, "nested", "inner"))
    hint = ->(path) { "\nTake it out of Git first, there: 'git rm -r --cached -- #{path}', then commit\n" }
    {
      "src" => "contains files tracked by Git#{hint["src"]}", "src/app.rb" => "is tracked by Git#{hint["src/app.rb"]}",
      "only" => "contains files tracked by Git in #{@tree}#{hint["only"]}", "src/app.rb/x" => "is inside src/app.rb, which is tracked by Git\n",
      "link" => "is a symbolic link\n", ".git" => "has a '.git' segment\n", "../x" => "has a '..' segment\n", "/etc" => "is an absolute path\n",
      "." => "is the whole repository\n", ".claude/worktrees/tree/x" => "is inside the worktree .claude/worktrees/tree\n",
      "nested" => "contains a Git repository (nested/inner/.git in #{@main})\n"
    }.each do |path, reason|
      unchanged { assert_equal "wt: invalid shared paths:\n  #{path}: #{reason}", run_wt("track", path, code: 20) }
    end
    ["", "a\nb", "caf\xE9"].each do |path|
      unchanged { assert_includes run_wt("track", path, code: 20), "cannot be a shared path: it must be UTF-8 text" }
    end
  end

  # "memory/../src" is not inside memory, and wt refuses it like every path of that form (finding 2 of the
  # review of PR #22).
  def test_a_path_that_only_looks_inside_a_shared_one
    {"memory/../src" => "has a '..' segment", "memory/../../etc" => "has a '..' segment", "memory/.git" => "has a '.git' segment",
     "memory/sub/.GIT/x" => "has a '.git' segment"}.each do |path, reason|
      unchanged do
        assert_equal "wt: invalid shared paths:\n  #{path}: #{reason}\n", run_wt("track", path, code: 20)
        assert_equal "wt: #{path} is not a shared path: 'wt tracked' lists them\n", run_wt("untrack", path, code: 20)
      end
    end
    # Written by hand next to memory, or without it: neither takes the other with it.
    by_hand = CONFIG.sub("  - memory\n", "  - memory\n  - memory/../src\n")
    {"memory" => "memory/../src", "memory/../src" => "memory"}.each do |path, other|
      File.write(@config, by_hand)
      run_wt("untrack", path)

      assert_equal "CLAUDE.md\n#{other}\n", run_wt("tracked")
    end
    File.write(@config, CONFIG.sub("  - memory\n", "  - memory/../src\n"))
    unchanged { assert_includes run_wt("track", "memory", code: 20), "memory/../src: has a '..' segment\n" }
  end

  def test_a_list_that_wt_cannot_change
    File.write(@config, "version: 1\npaths: [CLAUDE.md, memory]\n")
    unchanged do
      [%w[track docs], %w[untrack memory]].each do |command|
        assert_equal "wt: wt can change the list of paths of #{@config} only when each path is on a line of its own: run 'wt config edit'\n",
          run_wt(*command, code: 20)
      end
    end
  end

  def test_untrack_keeps_the_files_and_says_what_git_does_with_them
    share_docs
    write_file(@tree, "docs/a.md", "of the tree\n")
    write_file(@tree, "docs/new/c.md", "c\n")
    copies = [@main, @tree].map { snapshot(File.join(it, "docs")) }

    assert_equal "Removed docs from the shared paths in #{@config}. Its files stay in every worktree\n" \
                 "Removed from #{@exclude}: /docs. Git shows these paths again\n'git worktree remove' refuses a worktree that holds docs\n" \
                 "Not the same in #{@tree}: docs/a.md, docs/new/c.md\n" \
                 "wt synchronized nothing: run 'wt sync --all' for the paths that stay shared\n", run_wt("untrack", "docs/", dir: @tree)
    assert_equal copies, [@main, @tree].map { snapshot(File.join(it, "docs")) }
    assert_equal CONFIG, config
    assert_equal "/CLAUDE.md\n/memory\n", block
    run_wt("doctor")
    sync

    assert_equal copies, [@main, @tree].map { snapshot(File.join(it, "docs")) }
    assert_match(/docs/, git(@tree, "status", "--porcelain"))
    assert_raises(RuntimeError) { git(@main, "worktree", "remove", @tree) }
  end

  # The block gains no line for a path that no synchronization accepts: Git would hide files that wt never
  # synchronizes. A path that got its line when it was valid keeps it (finding 5 of the review of PR #22).
  def test_untrack_hides_no_path_that_wt_refuses
    run_wt("track", "late")
    File.symlink("memory", File.join(@tree, "link"))
    commit_file(@main, "src/app.rb", "x\n")
    write_file(@main, "nested/inner/x", "x\n")
    git(sandbox, "init", "-q", File.join(@main, "nested", "inner"))
    File.symlink("memory", File.join(@main, "late"))
    File.write(@config, config.sub("  - late\n", "  - late\n  - link\n  - src\n  - nested\n  - ../up\n  - notes\n"))
    run_wt("untrack", "CLAUDE.md")

    assert_equal "/memory\n/late\n/notes\n", block
    assert_equal "memory\nlate\nlink\nsrc\nnested\n../up\nnotes\n", run_wt("tracked")
    assert_match(/^\?\? link$/, git(@tree, "status", "--porcelain"))
    run_wt("untrack", "late")

    assert_equal "/memory\n/notes\n", block
  end

  def test_untrack_a_path_that_another_rule_of_git_hides
    share_docs
    File.write(@exclude, "docs/\n#{File.read(@exclude)}")
    out = run_wt("untrack", "docs")

    assert_includes out, "Another rule of Git still ignores docs: 'git worktree remove' deletes its copy in the worktree without a warning\n"
    refute_includes out, "Git shows"
  end

  def test_untrack_refuses
    unchanged do
      assert_equal "wt: docs is not a shared path: 'wt tracked' lists them\n", run_wt("untrack", "docs", code: 20)
      assert_equal "wt: memory/m.md is inside the shared path memory: wt cannot leave out a part of it\n", run_wt("untrack", "memory/m.md", code: 20)
    end
    run_wt("untrack", "CLAUDE.md")
    unchanged { assert_equal "wt: memory is the only shared path, and the list cannot be empty\n", run_wt("untrack", "memory", code: 20) }
  end

  # Decision of the user of 2026-12-22. `wt config edit` follows the same rule.
  def test_a_path_with_an_open_conflict_stays
    share_docs
    conflict
    id = run_wt("conflicts")[/c-\h{8}/]
    File.write(File.join(sandbox, "editor.sh"), "#!/bin/sh\nsed -i '/docs/d' \"$1\"\n")
    File.chmod(0o755, File.join(sandbox, "editor.sh"))
    message = "wt: there are open conflicts in a path that is no longer shared: resolve them, then run the command again\n" \
              "  docs/a.md (#{id}): wt resolve docs/a.md --worktree #{@tree} --manual\n"
    unchanged { assert_equal message, run_wt("untrack", "docs", code: 20) }
    code, _, err = wt("config", "edit", dir: @main, env: {"GIT_EDITOR" => File.join(sandbox, "editor.sh")})

    assert_equal 20, code
    assert err.start_with?(message), err
    # Another path may leave, and docs too once the conflict is closed.
    run_wt("untrack", "CLAUDE.md")
    run_wt("resolve", "docs/a.md", "--worktree", @tree, "--manual")
    run_wt("resolve", "docs/a.md", "--worktree", @tree, "--root")
    run_wt("untrack", "docs")
  end

  def test_the_conflict_of_a_worktree_that_is_gone_does_not_count
    share_docs
    conflict
    FileUtils.rm_rf(@tree)

    assert_includes run_wt("untrack", "docs"), "Removed docs from the shared paths"
  end

  # The exception of the user of 2026-12-22: every other command refuses the path too.
  def test_a_path_that_wt_cannot_synchronize_any_more_leaves_with_its_conflict
    share_docs
    conflict
    git(@main, "add", "-f", "docs/b.md")
    git(@main, "commit", "-q", "-m", "docs in Git")
    sync(code: 20)
    run_wt("resolve", "docs/a.md", "--worktree", @tree, "--root", code: 20)
    out = run_wt("untrack", "docs")

    assert_match(/^The conflict c-\h{8} \(docs\/a\.md\) stays in 'wt conflicts': wt could not synchronize its path any more$/, out)
    write_file(@main, "memory/new.md", "new\n")
    sync

    assert_equal "new\n", File.read(File.join(@tree, "memory/new.md"))
    assert_includes run_wt("conflicts"), "docs/a.md"
  end

  # Every synchronization waits for this resolution, which writes only a shared path.
  def test_a_resolution_that_stopped_halfway_keeps_its_path
    share_docs
    conflict
    run_wt("resolve", "docs/a.md", "--worktree", @tree, "--manual")
    kill = "Wt::ConflictRegistry.prepend(Module.new { def remove_journal(id) = Process.kill(:KILL, Process.pid) })\n"

    assert_nil wt_with_patch(kill, "resolve", "docs/a.md", "--worktree", @tree, "--root", dir: @main).first
    # A change that keeps the path goes on.
    run_wt("track", "notes")
    git(@main, "add", "-f", "docs/b.md")
    git(@main, "commit", "-q", "-m", "docs in Git")
    unchanged { assert_match(/stopped before it finished writing the replicas.*'wt resolve docs\/a\.md .* --root' again/, run_wt("untrack", "docs", code: 20)) }
    run_wt("resolve", "docs/a.md", "--worktree", @tree, "--root", code: 20)
    run_wt("untrack", "docs")
    sync
  end

  # The case of the issue (E59): the two commands alone, without a synchronization in between.
  def test_a_path_that_leaves_and_comes_back_deletes_nothing
    share_docs
    run_wt("untrack", "docs")
    File.unlink(File.join(@tree, "docs/a.md"))
    run_wt("track", "docs")
    sync

    assert_equal ["a\n", "a\n"], [@main, @tree].map { File.read(File.join(it, "docs/a.md")) }
    run_wt("untrack", "docs")
    FileUtils.rm_rf(File.join(@tree, "docs"))
    # Put back by hand: wt untrack alone took the base away.
    File.write(@config, config.sub("  - memory\n", "  - memory\n  - docs\n"))
    sync

    assert_equal [%w[a.md b.md]] * 2, [@main, @tree].map { Dir.children(File.join(it, "docs")).sort }
  end

  # wt track limits the bases to the paths of before: also when the path left by hand, unseen by wt.
  def test_track_after_a_change_by_hand
    share_docs
    File.write(@config, CONFIG)
    File.unlink(File.join(@tree, "docs/a.md"))
    run_wt("track", "docs")
    sync

    assert_equal "a\n", File.read(File.join(@main, "docs/a.md"))
  end

  def test_an_interruption_between_the_two_files
    kill = <<~RUBY
      Wt::AtomicFile.singleton_class.prepend(Module.new do
        def replace(file, target, text, &) = file.end_with?("config.yml") ? Process.kill(:KILL, Process.pid) : super
      end)
    RUBY
    {%w[track docs] => "has lines that wt init removes: /docs", %w[untrack memory] => "has no /memory"}.each do |command, problem|
      before = config

      assert_nil wt_with_patch(kill, *command, dir: @main).first
      assert_equal before, config
      assert_includes run_wt("doctor", code: 20), problem
      sync
      run_wt(*command)
      run_wt("doctor")
    end
    assert_equal "CLAUDE.md\ndocs\n", run_wt("tracked")
  end

  # wt track must know what is inside, for a Git repository; wt untrack only says less.
  def test_a_copy_that_wt_cannot_read
    share_docs
    write_file(@main, "notes/n.md", "n\n")
    File.chmod(0, File.join(@main, "notes"))

    assert_match(/\Awt: invalid shared paths:\n  notes: cannot read .*Permission denied/, run_wt("track", "notes", code: 20))
    File.chmod(0, File.join(@tree, "docs"))
    out = run_wt("untrack", "docs")

    assert_includes out, "Removed docs"
    refute_includes out, "Not the same"
  end

  # The bases of the pairs after config.yml: the next command does it, and the change is done.
  def test_a_registry_that_wt_cannot_write_at_the_end
    share_docs
    patch = "Wt::Pairs.prepend(Module.new { def keep_bases(paths) = paths.include?(\"docs\") ? super : raise(Wt::Error, \"no\") })\n"

    assert_equal 0, wt_with_patch(patch, "untrack", "docs", dir: @main).first
    File.unlink(File.join(@tree, "docs/a.md"))
    run_wt("track", "docs")
    sync

    assert_equal "a\n", File.read(File.join(@tree, "docs/a.md"))
  end

  def test_files_that_wt_may_not_write
    share_docs
    File.chmod(0o444, @exclude)
    unchanged { [%w[track notes], %w[untrack docs]].each { |command| assert_includes run_wt(*command, code: 20), "#{@exclude} is not writable" } }
    File.chmod(0o644, @exclude)
    File.chmod(0o444, @config)
    unchanged { [%w[track notes], %w[untrack docs]].each { |command| assert_includes run_wt(*command, code: 20), "#{@config} is not writable" } }
  end

  # config.yml changed by hand while wt writes: just before its rename.
  def test_a_change_by_hand_meanwhile_is_kept
    late = <<~RUBY
      Wt::AtomicFile.singleton_class.prepend(Module.new do
        def replace(file, target, text, &)
          File.write(file, File.read(file) + "# mine\n") if file.end_with?("config.yml")
          super
        end
      end)
    RUBY
    code, _, err = wt_with_patch(late.sub("\n\")", "\\n\")"), "track", "docs", dir: @main)

    assert_equal 20, code
    assert_includes err, "#{@config} changed meanwhile: wt did not overwrite it; run 'wt init' to update #{@exclude}"
    assert_equal "#{CONFIG}# mine\n", config
  end

  def test_the_lock
    File.write(@config, "#{CONFIG}lock_timeout_seconds: 0\n")
    held = File.join(sandbox, "held")
    holder = spawn("flock", File.join(@state, "sync.lock"), "-c", "touch '#{held}'; exec sleep 30", out: File::NULL)
    sleep 0.01 until File.exist?(held)
    unchanged { [%w[track docs], %w[untrack memory]].each { |command| assert_includes run_wt(*command, code: 11), "another wt process holds the lock" } }
  ensure
    Process.kill("TERM", holder)
    Process.wait(holder)
  end

  def test_commands_at_the_same_time_lose_nothing
    names = (1..6).map { "d#{it}" }
    pids = names.map { spawn(clean_env, *wt_command("track", it), chdir: @main, unsetenv_others: true, out: File::NULL) }

    assert_equal [0] * 6, pids.map { Process.wait2(it).last.exitstatus }

    assert_equal ["CLAUDE.md", "memory", *names], run_wt("tracked").split("\n").sort_by { [it.start_with?("d") ? 1 : 0, it] }
    run_wt("doctor")
  end

  def test_usage_errors_and_help
    errors = {[] => "missing <path>", %w[a b] => "unexpected argument 'b'", %w[a --json] => "invalid option: --json"}
    COMMANDS.each do |name|
      errors.each do |args, message|
        code, out, err = wt(name, *args, dir: @main)

        assert_equal [64, ""], [code, out]
        assert_includes err, "wt: #{message}\nUsage: wt #{name} <path>\n"
      end
    end
    help = run_wt("help")

    assert_match(/^  track <path> +Add a path to the shared paths$/, help)
    assert_match(/^  untrack <path> +Take a path out of the shared paths, and keep its files$/, help)
    assert_includes run_wt("help", "track"), "deletes nothing when it comes back"
    assert_includes run_wt("help", "untrack"), "Its files stay in every worktree"
  end

  def test_without_wt_init
    main = create_repo("alone")
    [%w[track docs], %w[untrack docs]].each do |command|
      assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], wt(*command, dir: main)
    end
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»; WtCommand starts wt with LC_ALL=C).
  HostilePaths::NAMES.each do |name|
    define_method(:"test_track_and_untrack_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      write_file(hostile.main, "docs è/ñ.md", "a\n")
      wt("sync", "--all", dir: hostile.main)

      COMMANDS.each do |command|
        code, out, err = wt_in(hostile, command, "docs è")

        refute_match BACKTRACE, err.b
        if hostile.refusal
          assert_equal [20, ""], [code, out], command
          assert_includes err.b, hostile.refusal.b
          next
        end

        assert_equal [0, ""], [code, err], command
        assert_includes out.b, "docs è".b
        # A root with a line break stops the synchronization, not these commands.
        assert_equal(hostile.unison_refusal ? 20 : 0, wt("sync", "--all", dir: hostile.main).first)
        assert_equal 0, wt("doctor", dir: hostile.main).first
        assert_equal !hostile.unison_refusal, File.exist?(File.join(hostile.dir, "docs è/ñ.md")) if name != :superproject
      end
    end
  end

  def test_inherited_git_variables_change_nothing
    other = create_repo("other")
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}

    assert_equal 0, wt("track", "docs", dir: @tree, env:).first
    assert_equal 0, wt("untrack", "memory", dir: @tree, env:).first
    assert_equal "CLAUDE.md\ndocs\n", run_wt("tracked")
    refute_path_exists File.join(other, ".git", "unison")
  end
end
