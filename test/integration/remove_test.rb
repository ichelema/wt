# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"
require_relative "../support/conflict_entries"

# `wt remove <path>` (ICH-730; WT_PLAN.md, sections 3 and 8, «Rimozione»): the pair of the worktree
# is synchronized, compared with the hub, then Git removes the worktree and wt deletes the pair.
# Real Git worktrees and the real Unison.
class RemoveTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths
  include ConflictEntries

  ARCHIVE = /\Aar\h{32}\z/
  BACKTRACE = /\.rb:\d+:in /
  USAGE = "Usage: wt remove <path> [--json] [--quiet]"
  UNSAFE = "the worktree was not removed: 'git worktree remove' deletes the shared files that are not synchronized"
  CONFLICT = "the worktree has an unresolved conflict"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "-b", "tree-branch")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def remove(*args, dir: @main, env: {}) = wt("remove", *args, dir:, env:)

  def marker(tree = @tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree = @tree) = File.read(marker(tree)).chomp

  def pairs_dir = File.join(@state, "pairs")

  def pair_dirs = Dir.children(pairs_dir).sort

  def registry_path = File.join(@state, "state", "pairs.json")

  def results_path = File.join(@state, "state", "results.json")

  def registry = File.exist?(registry_path) ? JSON.parse(File.read(registry_path))["pairs"] : []

  def registered_ids = registry.map { it["id"] }

  def results = File.exist?(results_path) ? JSON.parse(File.read(results_path))["pairs"] : {}

  def read(dir, relative) = File.read(File.join(dir, relative))

  # The paths that Git lists as linked worktrees, as bytes.
  def listed = git(@main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /n).drop(1).map { it.delete_prefix("worktree ".b) }

  def listed?(tree) = listed.include?(tree.b)

  # The shared files of a replica: relative path => content, or :directory.
  def contents(dir)
    entries = Dir.glob(%w[CLAUDE.md handoff.md memory memory/**/*], File::FNM_DOTMATCH, base: dir).reject { it.end_with?("/.") }
    entries.sort.to_h do |entry|
      path = File.join(dir, entry)
      [entry, File.directory?(path) ? :directory : File.read(path)]
    end
  end

  # Writes +files+ ({ relative => content }) in +dir+.
  def write_files(dir, files) = files.each { |relative, content| write_file(dir, relative, content) }

  # The hub holds +files+ and `wt attach` registers +tree+, which ends with them.
  def attached(tree = @tree, files = {"memory/a.md" => "a\n"})
    write_files(@main, files)
    code, out, err = wt("attach", tree, dir: @main)

    assert_equal [0, ""], [code, err], out
    pair_id(tree)
  end

  # What a refusal before the synchronization leaves as it is: the state of wt, the shared files of
  # the hub and of the worktree, the list of Git.
  def untouched(tree = @tree) = [snapshot(@state), contents(@main), File.directory?(tree) && contents(tree), listed]

  def removed_lines(tree, id, name: tree)
    ["[OK] #{name}: synchronization complete", "[REMOVED] #{name}: worktree removed",
      "[DELETED] #{name}: pair #{id} deleted (its worktree was removed)"]
  end

  # The pair of +tree+ is gone with the worktree: directory, entry and result.
  def assert_pair_deleted(id)
    refute_path_exists File.join(pairs_dir, id)
    refute_includes registered_ids, id
    refute_includes results.keys, id
  end

  # The worktree and its pair as they were: listed, with its directory, its entry and its marker.
  def assert_pair_kept(id, tree = @tree)
    assert listed?(tree), "Git no longer lists #{tree}"
    assert File.directory?(tree), tree
    assert_equal id, pair_id(tree)
    assert_includes registered_ids, id
    assert File.directory?(File.join(pairs_dir, id)), id
  end

  # T15 with the lock of another wt process: the removal is blocked as any other, with 11, the warning
  # and a JSON report (finding #3 of the review of PR #7).
  def test_t15_the_lock_of_another_process_blocks_the_removal
    id = attached
    File.write(File.join(@state, "config.yml"), "version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nlock_timeout_seconds: 1\n")
    write_file(@tree, "memory/a.md", "a, tree\n")
    before = untouched

    File.open(File.join(@state, "sync.lock"), File::RDWR) do |lock|
      lock.flock(File::LOCK_EX)
      code, out, err = remove(@tree)

      assert_equal [11, ""], [code, out]
      assert err.start_with?("wt: another wt process holds the lock "), err
      assert err.end_with?("; #{UNSAFE}\n"), err
      code, out, err = remove(@tree, "--json")
      document = JSON.parse(out)

      assert_equal [11, ""], [code, err]
      assert_equal [false, 11, false, @tree], document.values_at("ok", "code", "removed", "worktree")
      assert document["message"].end_with?("; #{UNSAFE}"), document["message"]
    end
    assert_equal before, untouched
    assert_pair_kept(id)
  end

  # T16 and T35, first part.
  def test_t16_remove_synchronizes_the_worktree_then_removes_it_and_deletes_its_pair
    id = attached(@tree, {"CLAUDE.md" => "rules\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n"})
    commit_file(@main, "tracked.md", "tracked\n")
    write_file(@tree, "memory/a.md", "a, changed in the worktree\n")
    write_file(@tree, "memory/new.md", "new\n")
    File.delete(File.join(@tree, "memory/b.md"))
    head = git(@main, "rev-parse", "HEAD")
    index = Digest::SHA256.file(File.join(@main, ".git", "index")).hexdigest
    status = git(@main, "status", "--porcelain", "--ignored")
    branch = git(@main, "rev-parse", "tree-branch")

    code, out, err = remove(@tree, env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err]
    assert_equal removed_lines(@tree, id), out.lines(chomp: true)
    assert_equal({"CLAUDE.md" => "rules\n", "memory" => :directory, "memory/a.md" => "a, changed in the worktree\n",
                  "memory/new.md" => "new\n"}, contents(@main))
    refute listed?(@tree)
    refute_path_exists @tree
    assert_pair_deleted(id)
    assert_equal [[], [], {}], [registry, pair_dirs, results]
    assert_equal [head, index, status, branch],
      [git(@main, "rev-parse", "HEAD"), Digest::SHA256.file(File.join(@main, ".git", "index")).hexdigest,
        git(@main, "status", "--porcelain", "--ignored"), git(@main, "rev-parse", "tree-branch")]
    assert_equal "tracked\n", read(@main, "tracked.md")
  end

  def test_help_and_usage_errors
    assert_match(/^  remove <path> \[--json\] \[--quiet\] +Synchronize a linked worktree, then remove it with Git$/,
      wt("help", dir: @main)[1])
    [%w[help remove], %w[remove --help], %w[remove -h]].each do |args|
      code, out, err = wt(*args, dir: @main)

      assert_equal [0, ""], [code, err], args.join(" ")
      assert_equal USAGE, out.lines(chomp: true).first
      assert_includes out, "--json"
      assert_includes out, "--quiet"
    end
    before = untouched
    [[[], "missing <path>"], [[@tree, @main], "unexpected argument '#{@main}'"], [["--force", @tree], "invalid option: --force"],
      [[@tree, "--all"], "invalid option: --all"]].each do |args, message|
      code, out, err = remove(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_equal ["wt: #{message}", USAGE, "Run 'wt help' for more information."], err.lines(chomp: true)
    end
    assert_equal before, untouched
  end

  # Refused with 20 before anything is synchronized or removed.
  def test_the_main_worktree_and_a_path_that_is_not_a_linked_worktree_are_refused
    attached
    write_file(@tree, "memory/a.md", "a, pending\n")
    plain = FileUtils.mkdir_p(File.join(sandbox, "plain")).first
    other = create_repo("other")
    foreign = add_worktree(other, File.join(sandbox, "foreign"), "--detach")
    subdirectory = FileUtils.mkdir_p(File.join(@tree, "src")).first
    before = untouched

    [[@main, "the main worktree cannot be removed: #{@main}"], [".", "the main worktree cannot be removed: ."],
      [plain, "not a linked worktree of #{@main}: #{plain}"], [foreign, "not a linked worktree of #{@main}: #{foreign}"],
      [subdirectory, "not a linked worktree of #{@main}: #{subdirectory}"],
      [File.join(sandbox, "missing"), "not a linked worktree of #{@main}: #{File.join(sandbox, "missing")}"]].each do |path, message|
      assert_equal [20, "", "wt: #{message}\n"], remove(path), path
      assert_equal before, untouched, path
    end
    assert_includes git(other, "worktree", "list", "--porcelain"), "worktree #{foreign}\n"
  end

  # A worktree that Git lists but wt cannot use: the message names the Git command that comes first.
  def test_a_worktree_that_git_lists_but_cannot_be_used_is_refused
    # A locked worktree whose directory is there without its .git needs repair, not prune (finding #7
    # of the review of PR #7).
    pruned, locked, broken, held = %w[pruned locked broken held].map { add_worktree(@main, File.join(sandbox, it), "--detach") }
    [pruned, locked, broken, held].each { attached(it) }
    FileUtils.rm_rf(pruned)
    git(@main, "worktree", "lock", locked)
    FileUtils.rm_rf(locked)
    File.delete(File.join(broken, ".git"))
    git(@main, "worktree", "lock", held)
    File.delete(File.join(held, ".git"))
    before = untouched

    {pruned => "its directory is gone: run 'git worktree repair <new path>' if you moved it, 'git worktree prune' otherwise",
     locked => "Git lists it as locked and its directory is gone: run 'git worktree unlock', then 'git worktree prune'",
     broken => "its directory is not a worktree that Git can use: run 'git worktree repair' if you moved it",
     held => "its directory is not a worktree that Git can use: run 'git worktree repair' if you moved it"}.each do |path, why|
      assert_equal [20, "", "wt: cannot remove #{path}: #{why}\n"], remove(path), path
      assert_equal before, untouched, path
      assert listed?(path), path
    end
  end

  # Git would delete the inner worktree too, with its shared files, also when it is ignored.
  def test_a_worktree_with_another_worktree_inside_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    attached(outer)
    attached(inner)
    message = "wt: cannot remove #{outer}: the worktree #{inner} is inside it, and 'git worktree remove' would delete it " \
              "too; remove that worktree first\n"
    before = untouched(outer)

    assert_equal [20, "", message], remove(outer)
    assert_equal before, untouched(outer)

    commit_file(outer, ".gitignore", "/inner/\n")
    before = untouched(outer)

    assert_equal [20, "", message], remove(outer)
    assert_equal before, untouched(outer)
    assert_equal "a\n", read(inner, "memory/a.md")
    assert listed?(inner)
  end

  # The main worktree is a worktree that Git lists too: moved by hand inside a linked worktree and
  # ignored there, `git worktree remove` would delete the whole repository (finding #5 of the review
  # of PR #7).
  def test_a_worktree_with_the_main_worktree_inside_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "--detach")
    main = File.join(outer, "hub")
    File.rename(@main, main)
    git(main, "worktree", "repair", outer)
    File.write(File.join(main, ".git", "info", "exclude"), "/hub/\n", mode: "a")
    @main = main
    @state = File.join(main, ".git", "unison")
    attached(outer)
    before = untouched(outer)

    assert_equal [20, "", "wt: cannot remove #{outer}: the main worktree #{main} is inside it, and 'git worktree " \
                          "remove' would delete it too\n"], remove(outer)
    assert_equal before, untouched(outer)
    assert_path_exists File.join(main, ".git")
  end

  # Git no longer lists the inner worktree at the path of the moved outer one, but its .git file
  # names a Git directory in <common dir>/worktrees: without the check, `git worktree remove` deletes
  # the inner worktree with its shared files (ICH-790).
  def test_a_worktree_moved_with_another_worktree_inside_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    attached(outer)
    attached(inner)
    write_file(inner, "memory/only-inner.md", "only inner\n")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    attached(moved)
    moved_inner = File.join(moved, "inner")
    message = "wt: cannot remove #{moved}: the worktree #{moved_inner} is inside it, and 'git worktree remove' would " \
              "delete it too; remove that worktree first\n"
    before = untouched(moved)

    code, out, err = remove(moved)

    assert_equal [20, "", message], [code, out, err]
    assert_equal before, untouched(moved)
    assert_equal "only inner\n", read(moved_inner, "memory/only-inner.md")
    refute_path_exists File.join(@main, "memory/only-inner.md")
  end

  # With relative paths, moving the outer worktree to another depth leaves the .git file of the inner
  # one pointing to a Git directory that does not exist: `git worktree remove` deletes the inner
  # worktree, and wt cannot tell whether its Git directory was one of the repository (ICH-790).
  def test_a_relative_path_of_an_inner_worktree_that_does_not_resolve_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "--relative-paths", "-b", "outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--relative-paths", "--detach")
    assert File.read(File.join(inner, ".git")).start_with?("gitdir: ../"), "the inner worktree has no relative gitdir"
    deep = File.join(sandbox, "deep", "outer2")
    FileUtils.mkdir_p(File.dirname(deep))
    git(@main, "worktree", "move", outer, deep)
    moved_inner = File.join(deep, "inner")
    write_file(moved_inner, "memory/only-inner.md", "only inner\n")

    code, out, err = remove(deep)

    assert_equal [20, ""], [code, out]
    assert err.start_with?("wt: cannot remove #{deep}: wt cannot tell whether #{moved_inner} is a worktree of this " \
                           "repository: its .git points to "), err
    assert err.end_with?("which does not exist; move or delete #{moved_inner}, or run 'git worktree repair'\n"), err
    assert_equal "only inner\n", read(moved_inner, "memory/only-inner.md")
    refute_path_exists File.join(@main, "memory/only-inner.md")
  end

  # `git worktree prune` deletes the Git directory of a worktree whose directory moved with the outer
  # one; the inner directory stays with its .git pointing there (ICH-790).
  def test_a_pruned_worktree_inside_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    add_worktree(@main, File.join(outer, "inner"), "--detach")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    git(@main, "worktree", "prune")
    moved_inner = File.join(moved, "inner")
    write_file(moved_inner, "memory/only-inner.md", "only inner\n")

    code, out, err = remove(moved)

    assert_equal [20, ""], [code, out]
    assert err.start_with?("wt: cannot remove #{moved}: wt cannot tell whether #{moved_inner} is a worktree of this " \
                           "repository: its .git points to "), err
    assert err.end_with?("which does not exist; move or delete #{moved_inner}, or run 'git worktree repair'\n"), err
    assert_equal "only inner\n", read(moved_inner, "memory/only-inner.md")
    refute listed?(File.join(outer, "inner"))
  end

  # Git accepts a .git that is a symbolic link to the gitfile of a worktree: the search reads it as
  # Git does (ICH-790).
  def test_an_inner_worktree_whose_git_is_a_symbolic_link_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    add_worktree(@main, File.join(outer, "inner"), "--detach")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    moved_inner = File.join(moved, "inner")
    gitfile = File.join(sandbox, "inner-gitfile")
    File.rename(File.join(moved_inner, ".git"), gitfile)
    File.symlink(gitfile, File.join(moved_inner, ".git"))
    message = "wt: cannot remove #{moved}: the worktree #{moved_inner} is inside it, and 'git worktree remove' would " \
              "delete it too; remove that worktree first\n"

    code, out, err = remove(moved)

    assert_equal [20, "", message], [code, out, err]
    assert_path_exists moved_inner
    assert File.symlink?(File.join(moved_inner, ".git"))
  end

  # A gitdir that exists but is not a directory: the Git directory of the inner worktree replaced by
  # a file. It still lies in <common dir>/worktrees, and Git deletes the inner worktree with the outer
  # one (finding 2 of the review of PR #16).
  def test_an_inner_git_directory_replaced_by_a_file_is_refused
    File.write(File.join(@main, ".git", "info", "exclude"), "/inner/\n", mode: "a")
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    add_worktree(@main, File.join(outer, "inner"), "--detach")
    moved = File.join(sandbox, "outer2")
    git(@main, "worktree", "move", outer, moved)
    attached(moved)
    admin = File.join(@main, ".git", "worktrees", "inner")
    FileUtils.rm_r(admin)
    File.write(admin, "not a directory\n")
    moved_inner = File.join(moved, "inner")
    write_file(moved_inner, "memory/only-inner.md", "only inner\n")
    message = "wt: cannot remove #{moved}: the worktree #{moved_inner} is inside it, and 'git worktree remove' would " \
              "delete it too; remove that worktree first\n"
    before = untouched(moved)

    code, out, err = remove(moved)

    assert_equal [20, "", message], [code, out, err]
    assert_equal before, untouched(moved)
    assert_equal "only inner\n", read(moved_inner, "memory/only-inner.md")
  end

  # A gitdir elsewhere that exists but is not a directory, and a gitdir line with a NUL byte, which
  # names no path at all: neither leads to an existing directory, so wt cannot tell whether Git would
  # delete them (findings 2 and 3 of the review of PR #16). 20, without a backtrace.
  def test_a_gitdir_that_leads_to_no_directory_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    id = attached(outer)
    sub = FileUtils.mkdir_p(File.join(outer, "inner")).first
    target = File.join(sandbox, "a-file")
    File.write(target, "x\n")
    {"gitdir: #{target}\n" => "#{target}, which is not a directory",
     "gitdir: foo\0bar\n" => "#{sub}/foo\\0bar, which does not exist"}.each do |line, shown|
      File.binwrite(File.join(sub, ".git"), line)

      code, out, err = remove(outer)

      assert_equal [20, "", "wt: cannot remove #{outer}: wt cannot tell whether #{sub} is a worktree of this " \
                            "repository: its .git points to #{shown}; move or delete #{sub}, or run 'git worktree " \
                            "repair'\n"], [code, out, err]
      assert listed?(outer)
      assert_pair_kept(id, outer)
    end
  end

  # A worktree of a nested repository inside the target: its .git points to a Git directory of that
  # repository, not to <common dir>/worktrees of this one, so the search does not block it (ICH-790).
  def test_a_worktree_of_a_nested_repository_inside_is_not_refused_by_the_search
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    write_file(outer, ".gitignore", "/nested/\n/nested-wt/\n")
    git(outer, "add", ".gitignore")
    git(outer, "commit", "-q", "-m", "ignore the nested repository")
    nested = File.join(outer, "nested")
    git(sandbox, "init", "-q", "-b", "main", nested)
    git(nested, "config", "maintenance.auto", "false")
    git(nested, "config", "gc.auto", "0")
    git(nested, "commit", "-q", "--allow-empty", "-m", "initial commit")
    add_worktree(nested, File.join(outer, "nested-wt"), "--detach")
    id = attached(outer)

    code, out, err = remove(outer)

    assert_equal [0, ""], [code, err], out
    assert_equal removed_lines(outer, id), out.lines(chomp: true)
    refute listed?(outer)
    assert_pair_deleted(id)
  end

  # A directory that wt cannot read inside the target: it may hold a worktree that Git would delete
  # with the target, so the removal stops before any synchronization (ICH-790).
  def test_an_unreadable_directory_inside_the_worktree_is_refused
    outer = add_worktree(@main, File.join(sandbox, "outer"), "-b", "outer")
    id = attached(outer)
    locked = FileUtils.mkdir_p(File.join(outer, "locked")).first
    File.chmod(0o000, locked)

    code, out, err = remove(outer)

    assert_equal [20, ""], [code, out]
    assert err.start_with?("wt: cannot remove #{outer}: cannot read #{locked}: "), err
    assert err.end_with?("; wt cannot tell whether a worktree is inside it\n"), err
    assert listed?(outer)
    assert_pair_kept(id, outer)
  ensure
    File.chmod(0o700, locked) if locked && File.exist?(locked)
  end

  # A `git worktree move X A/x` during the synchronization: Git lists X inside A before the removal,
  # and no .git file can show it, since X was listed all along (ICH-790).
  def test_a_worktree_moved_inside_during_the_synchronization_is_refused
    tree = add_worktree(@main, File.join(sandbox, "a"), "-b", "a")
    moved_in = add_worktree(@main, File.join(sandbox, "x"), "--detach")
    id = attached(tree)
    write_file(tree, "memory/a.md", "a, tree\n")
    moved_to = File.join(tree, "x")
    bin = FileUtils.mkdir_p(File.join(sandbox, "bin")).first
    flag = File.join(sandbox, "moved")
    File.write(File.join(bin, "unison"), <<~SH, perm: 0o755)
      #!/bin/sh
      #{Shellwords.escape(find_program("unison"))} "$@"
      status=$?
      if [ ! -e #{Shellwords.escape(flag)} ]; then
        : > #{Shellwords.escape(flag)}
        #{Shellwords.escape(find_program("git"))} -C #{Shellwords.escape(@main)} worktree move #{Shellwords.escape(moved_in)} #{Shellwords.escape(moved_to)}
      fi
      exit $status
    SH
    path = [bin, clean_path].join(File::PATH_SEPARATOR)

    code, out, err = remove(tree, env: {"PATH" => path})

    assert_equal 20, code
    assert_equal "[OK] #{tree}: synchronization complete\n", out
    assert_equal "wt: cannot remove #{tree}: the worktree #{moved_to} is inside it, and 'git worktree remove' would " \
                 "delete it too; remove that worktree first; #{UNSAFE}\n", err
    assert_path_exists moved_to
    assert_path_exists tree
    assert listed?(tree)
    assert_pair_kept(id, tree)
  end

  # A non-ASCII target, a worktree inside it with a name that is not UTF-8, LC_ALL=C and inherited
  # Git variables: the refusal keeps the bytes and no backtrace (ICH-790).
  def test_a_moved_worktree_with_a_non_ascii_path_and_a_non_utf8_inner_under_lc_all_c_is_refused
    main = create_repo("main ñ")
    assert_equal 0, wt("init", dir: main).first
    @main = main
    @state = File.join(main, ".git", "unison")
    outer = add_worktree(main, File.join(sandbox, "outer ñ"), "-b", "outer")
    inner_name = "in\xE9".b
    inner = add_worktree(main, File.join(outer.b, inner_name), "--detach")
    attached(outer)
    write_file(inner, "memory/only-inner.md", "only inner\n")
    moved = File.join(sandbox, "outer2 ñ")
    git(main, "worktree", "move", outer, moved)
    other = create_repo("other")
    add_worktree(other, File.join(sandbox, "other-tree"), "--detach")
    before_other = snapshot(other)
    moved_inner = File.join(moved.b, inner_name)
    message = "wt: cannot remove ".b + moved.b + ": the worktree ".b + moved_inner +
      " is inside it, and 'git worktree remove' would delete it too; remove that worktree first\n".b

    code, out, err = wt("remove", moved.b, dir: main,
      env: {"LC_ALL" => "C", "GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})

    refute_match BACKTRACE, err.b
    assert_equal [20, ""], [code, out]
    assert_equal message, err.b
    assert_equal "only inner\n", read(moved_inner, "memory/only-inner.md")
    assert File.directory?(moved)
    assert_equal before_other, snapshot(other)
  end

  # T15: a pair that does not end with 0 blocks the removal with its code; worktree and pair stay.
  def assert_blocked(code, out, err, expected_code, cause, id)
    assert_equal expected_code, code, out
    refute_includes out, "[REMOVED]"
    refute_includes out, "[DELETED]"
    assert_equal "wt: #{cause}; #{UNSAFE}\n", err
    assert_pair_kept(id)
  end

  def test_t15_a_conflict_of_contents_blocks_the_removal
    id = attached
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(@tree, "memory/a.md", "a, tree\n")

    code, out, err = remove(@tree)

    assert_blocked(code, out, err, 10, CONFLICT, id)
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (merge conflict)", "  id: #{conflict_id("memory/a.md")}",
      "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(@tree)} --manual",
      "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    assert_equal ["a, hub\n", "a, tree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal "conflict", results.fetch(id)["outcome"]
  end

  def test_t15_a_delete_modify_conflict_blocks_the_removal
    id = attached(@tree, {"memory/a.md" => "a\n", "memory/b.md" => "b\n"})
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, tree\n")

    code, out, err = remove(@tree)

    assert_blocked(code, out, err, 10, CONFLICT, id)
    assert_equal "[CONFLICT] #{@tree}: memory/a.md (conflicting updates)", out.lines(chomp: true).first
    assert_equal "a, tree\n", read(@tree, "memory/a.md")
  end

  # A shared directory that wt cannot read: the search for a worktree inside the worktree stops the
  # removal before any synchronization (decision of the user of 2026-12-19, ICH-790). The error of a
  # transfer of Unison is the next test.
  def test_t15_an_unreadable_shared_directory_blocks_the_removal
    id = attached
    write_file(@tree, "memory/locked/inside.md", "inside\n")
    locked = File.join(@tree, "memory/locked")
    File.chmod(0o000, locked)
    before = snapshot(@state)

    code, out, err = remove(@tree)

    File.chmod(0o700, locked)

    assert_equal [20, ""], [code, out]
    assert err.start_with?("wt: cannot remove #{@tree}: cannot read #{locked}: "), err
    assert err.end_with?("; wt cannot tell whether a worktree is inside it\n"), err
    assert_equal before, snapshot(@state)
    assert_pair_kept(id)
    assert_equal "inside\n", read(@tree, "memory/locked/inside.md")
  ensure
    File.chmod(0o700, locked) if locked && File.exist?(locked)
  end

  # Unison cannot write in the worktree: an error of the transfer that only Unison finds.
  def test_t15_an_error_of_unison_blocks_the_removal
    id = attached
    write_file(@main, "memory/new.md", "new\n")
    memory = File.join(@tree, "memory")
    File.chmod(0o555, memory)

    code, out, err = remove(@tree)

    File.chmod(0o700, memory)

    assert_equal 20, code, out
    assert_match(/\A\[ERROR\] #{Regexp.escape(@tree)}: memory\/new.md: /, out)
    assert_equal "wt: the synchronization of the worktree failed; #{UNSAFE}\n", err
    refute_includes out, "[REMOVED]"
    assert_pair_kept(id)
    refute_path_exists File.join(@tree, "memory/new.md")
    assert_equal "error", results.fetch(id)["outcome"]
  ensure
    File.chmod(0o700, memory) if memory && File.exist?(memory)
  end

  # A pair in recovery: only `wt attach` starts a new base, and the message says so.
  def test_t15_a_pair_in_recovery_blocks_the_removal
    id = attached
    write_file(@tree, "memory/b.md", "b\n")
    dir = File.join(pairs_dir, id)
    Dir.children(dir).grep(ARCHIVE).each { File.delete(File.join(dir, it)) }

    code, out, err = remove(@tree)
    cause = "pair #{id} (#{@tree}): the Unison archives changed or disappeared since the last synchronization; " \
            "recovery needed, nothing was synchronized; 'wt attach #{Shellwords.escape(@tree)}' starts a new base"

    assert_equal 20, code, out
    assert_equal 1, out.lines.size, out
    assert out.start_with?("[ERROR] #{@tree}: #{cause}"), out
    assert err.start_with?("wt: #{cause}"), err
    assert err.end_with?("; #{UNSAFE}\n"), err
    assert_pair_kept(id)
    refute_path_exists File.join(@main, "memory/b.md")
  end

  # T17: a shared path tracked in the branch of the worktree stops the pair before Unison.
  def test_t15_a_shared_path_tracked_in_the_branch_of_the_worktree_blocks_the_removal
    id = attached
    write_file(@tree, "memory/x.md", "x\n")
    git(@tree, "add", "-f", "--", "memory/x.md")
    git(@tree, "commit", "-q", "-m", "track a shared path")

    code, out, err = remove(@tree)

    assert_equal [20, ""], [code, out]
    assert err.start_with?("wt: invalid paths in the allowlist:\n  memory: contains files tracked by Git in #{@tree}"), err
    assert err.end_with?("; #{UNSAFE}\n"), err
    assert_pair_kept(id)
    assert_equal "error", results.fetch(id)["outcome"]
  end

  # Only the pair of the target decides: a conflict of another pair does not block the removal.
  def test_a_conflict_of_another_pair_does_not_block_the_removal
    other = add_worktree(@main, File.join(sandbox, "a"), "--detach")
    other_id = attached(other)
    id = attached
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(other, "memory/a.md", "a, other\n")

    assert_equal 10, wt("sync", dir: other).first
    write_file(@main, "memory/a.md", "a\n")

    code, out, err = remove(@tree)

    assert_equal [0, ""], [code, err]
    assert_equal removed_lines(@tree, id), out.lines(chomp: true)
    refute listed?(@tree)
    assert_pair_deleted(id)
    assert_pair_kept(other_id, other)
    assert_equal "conflict", results.fetch(other_id)["outcome"]
  end

  # A worktree without a pair follows the rules of `wt sync` (D14).
  def test_an_unregistered_worktree_without_files_of_its_own_is_registered_synchronized_and_removed
    write_file(@main, "memory/a.md", "a\n")
    write_file(@tree, "memory/a.md", "a\n")

    code, out, err = remove(@tree)

    assert_equal [0, ""], [code, err]
    id = out[/\A\[REGISTERED\] #{Regexp.escape(@tree)}: new pair (\h{16})\n/, 1]

    assert id, out
    assert_equal ["[REGISTERED] #{@tree}: new pair #{id}", *removed_lines(@tree, id)], out.lines(chomp: true)
    refute listed?(@tree)
    assert_pair_deleted(id)
    assert_equal [[], []], [registry, pair_dirs]
  end

  def test_an_unregistered_worktree_with_files_of_its_own_is_not_removed
    write_file(@main, "memory/a.md", "a\n")
    write_file(@tree, "memory/a.md", "a, mine\n")
    # The first refusal saves the hub (ICH-809), then nothing changes any more.
    assert_equal 10, remove(@tree).first
    before = untouched

    code, out, err = remove(@tree)
    attach = "wt attach #{Shellwords.escape(@tree)}"

    assert_equal [10, "[UNREGISTERED] #{@tree}: its shared files differ from the hub: memory/a.md\n  action: #{attach}\n",
      "wt: the worktree has shared files of its own and no pair: run '#{attach}'; #{UNSAFE}\n"], [code, out, err]
    assert_equal before, untouched
    refute_path_exists marker
  end

  # A file changed after the synchronization and before the comparison, without a race: a driver
  # runs the CLI in its own process and writes the file at the moment the mode names. "before"
  # writes it before the first reading of the replicas, "between" between the two readings.
  CHANGE_DRIVER = <<~RUBY
    require "wt"
    mode, file = ARGV.shift(2)
    write = -> { File.write(file, "late\\n") }
    Wt::Sync.prepend(Module.new do
      define_method(:compare_with_hub) do |worktree|
        if mode == "before" then write.call
        else
          readings = 0
          Wt::Manifest.singleton_class.prepend(Module.new do
            define_method(:of) do |root, paths|
              readings += 1
              write.call if readings == 3
              super(root, paths)
            end
          end)
        end
        super(worktree)
      end
    end)
    exit Wt::CLI.run(ARGV)
  RUBY

  def test_a_file_changed_after_the_synchronization_blocks_the_removal_with_11
    needs_ruby "it loads Ruby code into wt"
    id = attached
    {"before" => "the worktree and the hub still differ", "between" => "a replica changed while wt compared it with the hub"}
      .each do |mode, message|
      late = File.join(@tree, "memory/late-#{mode}.md")

      code, out, err = run_clean(RbConfig.ruby, *COVERAGE_OPTIONS, "-I", File.join(ROOT, "lib"), "-e", CHANGE_DRIVER,
        mode, late, "remove", @tree, dir: @main)

      assert_equal [11, "[OK] #{@tree}: synchronization complete\n", "wt: #{message}: memory/late-#{mode}.md; #{UNSAFE}\n"],
        [code, out, err], mode
      assert_pair_kept(id)
      assert_equal "late\n", read(@tree, "memory/late-#{mode}.md")
    end
  end

  # Git refuses (exit 128) and changes nothing: wt prints every line of its error, the pair stays
  # registered and synchronized. The expected text is the one Git prints here, without a locale.
  def assert_git_refuses(id, written: {})
    git_error = Open3.capture3({"LC_ALL" => "C"}, "git", "worktree", "remove", @tree, chdir: @main)
    write_files(@main, written)

    assert_equal 128, git_error.last.exitstatus, git_error[1]
    code, out, err = remove(@tree)

    assert_equal [20, "[OK] #{@tree}: synchronization complete\n"], [code, out]
    assert_equal "wt: git worktree remove failed: #{git_error[1].strip}; the pair stays registered and synchronized\n", err
    assert_pair_kept(id)
    refute_empty registry.find { it["id"] == id }["archives"]
    assert_equal "ok", results.fetch(id)["outcome"]
    written.each { |relative, content| assert_equal content, read(@tree, relative) }
    git_error[1]
  end

  def test_git_refuses_a_worktree_with_a_changed_tracked_file
    write_file(@tree, "tracked.md", "tracked\n")
    git(@tree, "add", "tracked.md")
    git(@tree, "commit", "-q", "-m", "track a file")
    id = attached
    write_file(@tree, "tracked.md", "changed\n")

    assert_includes assert_git_refuses(id, written: {"memory/a.md" => "a, from the hub\n"}), "contains modified or untracked files"
  end

  def test_git_refuses_a_worktree_with_an_untracked_file
    id = attached
    write_file(@tree, "untracked.md", "untracked\n")

    assert_includes assert_git_refuses(id), "contains modified or untracked files"
  end

  def test_git_refuses_a_locked_worktree_with_two_lines
    id = attached
    git(@main, "worktree", "lock", @tree)

    assert_equal 2, assert_git_refuses(id).lines.size
  end

  def test_git_refuses_a_worktree_with_a_submodule
    git(@tree, "-c", "protocol.file.allow=always", "submodule", "add", "-q", create_repo("library"), "sub")
    git(@tree, "commit", "-q", "-m", "add the submodule")
    id = attached

    assert_includes assert_git_refuses(id), "submodule"
  end

  # Git removes the worktree from its list, then stops on a directory it cannot delete (exit 255):
  # the worktree was removed, so its pair is deleted, and the command ends with 20.
  def test_git_that_fails_after_it_removed_the_worktree_from_its_list
    commit_file(@main, ".gitignore", "/cache/\n")
    tree = add_worktree(@main, File.join(sandbox, "cached"), "--detach")
    id = attached(tree)
    write_file(tree, "cache/inside", "inside\n")
    File.chmod(0o555, File.join(tree, "cache"))

    code, out, err = remove(tree)

    assert_equal 20, code, out
    assert_equal ["[OK] #{tree}: synchronization complete", "[REMOVED] #{tree}: worktree removed",
      "[DELETED] #{tree}: pair #{id} deleted (its worktree was removed)"], out.lines(chomp: true)
    assert_match(/\Awt: the worktree was removed, but Git stopped with an error: .+; some files may be left in its directory\n\z/m, err)
    refute listed?(tree)
    assert_pair_deleted(id)
    assert_path_exists File.join(tree, "cache/inside")
  end

  def test_remove_from_inside_the_worktree
    id = attached
    write_file(@tree, "memory/a.md", "a, from the worktree\n")
    subdirectory = FileUtils.mkdir_p(File.join(@tree, "src")).first

    assert_equal [0, "#{removed_lines(@tree, id).join("\n")}\n", ""], remove(".", dir: @tree)
    assert_equal "a, from the worktree\n", read(@main, "memory/a.md")
    refute listed?(@tree)
    assert_pair_deleted(id)

    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    other_id = attached(other)
    deep = FileUtils.mkdir_p(File.join(other, "src/deep")).first

    assert_equal [0, "#{removed_lines(other, other_id).join("\n")}\n", ""], remove("../..", dir: deep)
    refute listed?(other)
    assert_pair_deleted(other_id)
    refute_path_exists subdirectory
  end

  def test_json_reports_the_removal_and_the_refusal
    id = attached

    code, out, err = remove(@tree, "--json")
    document = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal 1, out.lines.size
    assert_equal({"ok" => true, "code" => 0, "message" => nil, "worktree" => @tree, "removed" => true},
      document.slice("ok", "code", "message", "worktree", "removed"))
    assert_equal [[@tree, id, "ok"]], document["pairs"].map { it.values_at("worktree", "id", "outcome") }
    assert_equal [{"worktree" => @tree, "id" => id, "reason" => "removed", "error" => nil, "kept" => []}],
      document["deleted"]

    code, out, err = remove(@main, "--json")
    document = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    assert_equal({"ok" => false, "code" => 20, "all" => false, "dry_run" => false, "passes" => nil, "converged" => nil,
                   "message" => "the main worktree cannot be removed: #{@main}", "pairs" => [], "unregistered" => [],
                   "skipped" => [], "deleted" => [], "orphans" => [], "leftovers" => [], "warnings" => [], "worktree" => @main, "removed" => false}, document)
  end

  def test_quiet_keeps_only_the_removal
    id = attached

    assert_equal [0, "[REMOVED] #{@tree}: worktree removed\n", ""], remove("--quiet", @tree)
    assert_pair_deleted(id)

    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    other_id = attached(other)
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(other, "memory/a.md", "a, other\n")
    code, out, = remove(other, "--quiet")

    assert_equal [10, "[CONFLICT] #{other}: memory/a.md (merge conflict)\n" \
                      "  id: #{conflict_id("memory/a.md")}\n" \
                      "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(other)} --manual\n" \
                      "[PARTIAL] #{other}: other non-conflicting paths synchronized\n"], [code, out]
    assert_pair_kept(other_id, other)
  end

  # The cleanup of another pair fails: the removal goes on, and the command ends with 20.
  # A removal blocked by a conflict, in a command where the deletion of another pair failed: the
  # error wins, as in `wt sync`, and the message keeps the cause of the block (decision of the user
  # of 2026-12-14, finding #2 of the second review of PR #7).
  def test_a_failed_deletion_of_another_pair_turns_a_blocked_removal_into_an_error
    gone = add_worktree(@main, File.join(sandbox, "gone"), "--detach")
    gone_id = attached(gone)
    id = attached
    git(@main, "worktree", "remove", "--force", gone)
    dir = File.join(pairs_dir, gone_id)
    File.chmod(0o555, dir)
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(@tree, "memory/a.md", "a, tree\n")

    code, out, err = remove(@tree)

    File.chmod(0o700, dir)
    message = "cannot delete #{dir}: Permission denied"

    assert_equal 20, code, out
    assert out.start_with?("[ERROR] #{gone}: #{message}"), out
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (merge conflict)\n"
    assert err.start_with?("wt: #{CONFLICT}; #{UNSAFE}; #{message}"), err
    assert_pair_kept(id)
    assert_includes registered_ids, gone_id
  ensure
    File.chmod(0o700, dir) if dir && File.exist?(dir)
  end

  def test_a_failed_deletion_of_another_pair_does_not_stop_the_removal
    gone = add_worktree(@main, File.join(sandbox, "gone"), "--detach")
    gone_id = attached(gone)
    id = attached
    git(@main, "worktree", "remove", "--force", gone)
    dir = File.join(pairs_dir, gone_id)
    File.chmod(0o555, dir)

    code, out, err = remove(@tree)

    File.chmod(0o700, dir)
    message = "cannot delete #{dir}: Permission denied"

    assert_equal 20, code, out
    lines = out.lines(chomp: true)

    assert_match(/\A\[ERROR\] #{Regexp.escape(gone)}: #{Regexp.escape(message)}/, lines.first)
    assert_equal removed_lines(@tree, id), lines.drop(1)
    assert_match(/\Awt: the worktree was removed; #{Regexp.escape(message)}.*\n\z/, err)
    refute listed?(@tree)
    assert_pair_deleted(id)
    assert_includes registered_ids, gone_id

    code, out, = wt("sync", dir: @main)

    assert_equal 0, code
    assert_includes out, "[DELETED] #{gone}: pair #{gone_id} deleted (its worktree is no longer listed by Git)\n"
  ensure
    File.chmod(0o700, dir) if dir && File.exist?(dir)
  end

  # G9: the argument is a path from the current directory, never the name of a worktree.
  def test_a_link_in_the_current_directory_names_the_worktree_it_points_to
    foo = add_worktree(@main, File.join(sandbox, "foo"), "--detach")
    named = add_worktree(@main, File.join(@main, ".wts", "a"), "--detach")
    foo_id = attached(foo)
    named_id = attached(named)
    File.symlink(foo, File.join(@main, "a"))

    code, out, err = remove("a")

    assert_equal [0, ""], [code, err]
    assert_equal removed_lines(foo, foo_id), out.lines(chomp: true)
    refute listed?(foo)
    assert_pair_deleted(foo_id)
    assert_pair_kept(named_id, named)
  end

  # Ambiente ostile (CLAUDE.md): names that are not ASCII or not valid UTF-8, as arguments in bytes.
  %i[non_ascii not_utf8].each do |name|
    define_method(:"test_remove_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      @main = hostile.main
      @state = File.join(hostile.main, ".git", "unison")
      id = attached(hostile.dir)

      code, out, err = wt("remove", hostile.dir.b, dir: hostile.main)

      refute_match BACKTRACE, err
      assert_equal [0, ""], [code, err]
      assert_equal removed_lines(hostile.dir, id).map(&:b), out.b.lines(chomp: true)
      refute listed?(hostile.dir)
      assert_pair_deleted(id)
    end
  end

  # Git refuses the worktree, then stops after it removed it from its list: its stderr names the path
  # with bytes that may not be UTF-8, and the message keeps them as U+FFFD instead of a backtrace
  # (finding #1 of the second review of PR #7).
  %i[non_ascii not_utf8].each do |name|
    define_method(:"test_git_that_fails_in_the_#{name}_case_is_reported") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      @main = hostile.main
      @state = File.join(hostile.main, ".git", "unison")
      id = attached(hostile.dir)
      write_file(hostile.dir, "untracked.md", "untracked\n")

      code, out, err = wt("remove", hostile.dir.b, dir: hostile.main)

      refute_match BACKTRACE, err.b
      assert_equal 20, code, err
      assert_equal ["[OK] #{hostile.dir}: synchronization complete".b], out.b.lines(chomp: true)
      assert err.b.start_with?("wt: git worktree remove failed: ".b), err
      assert_pair_kept(id, hostile.dir)
      code, out, = wt("remove", hostile.dir.b, "--json", dir: hostile.main)

      assert_equal [20, false], [code, JSON.parse(out)["removed"]]

      File.delete(File.join(hostile.dir, "untracked.md"))
      File.write(File.join(hostile.main, ".git", "info", "exclude"), "/cache/\n", mode: "a")
      write_file(hostile.dir, "cache/inside", "inside\n")
      File.chmod(0o555, File.join(hostile.dir, "cache"))
      code, out, err = wt("remove", hostile.dir.b, dir: hostile.main)

      refute_match BACKTRACE, err.b
      assert_equal 20, code, err
      assert_includes out.b, "[REMOVED] #{hostile.dir}: worktree removed".b
      assert err.b.start_with?("wt: the worktree was removed, but Git stopped with an error: ".b), err
      assert_pair_deleted(id)
    end
  end

  def test_remove_in_a_removed_directory_removes_nothing
    id = attached
    before = untouched

    code, out, err = wt_in_a_removed_directory(File.join(@main, "removed"), "remove", @tree)

    refute_match BACKTRACE, err
    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: .*No such file or directory.*\n\z/, err)
    assert_equal before, untouched
    assert_pair_kept(id)
  end

  # Git sets GIT_DIR for a hook or an alias: the worktree to remove is the one of the repository of
  # the current directory.
  def test_inherited_git_variables_do_not_change_the_worktree_to_remove
    id = attached
    other = create_repo("other")
    other_tree = add_worktree(other, File.join(sandbox, "other-tree"), "--detach")
    before = snapshot(other)

    code, out, err = remove(@tree, env: {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})

    assert_equal [0, ""], [code, err]
    assert_equal removed_lines(@tree, id), out.lines(chomp: true)
    refute listed?(@tree)
    assert_equal before, snapshot(other)
    assert File.directory?(other_tree)
  end

  def test_remove_the_inner_one_of_two_nested_worktrees
    hostile = hostile_case(:nested_worktree)
    assert_equal 0, wt("init", dir: hostile.main).first
    @main = hostile.main
    @state = File.join(hostile.main, ".git", "unison")
    outer = File.dirname(hostile.dir)
    outer_id = attached(outer)
    id = attached(hostile.dir)

    code, out, err = remove(hostile.dir, dir: outer)

    assert_equal [0, ""], [code, err]
    assert_equal removed_lines(hostile.dir, id), out.lines(chomp: true)
    refute listed?(hostile.dir)
    assert_pair_deleted(id)
    assert_pair_kept(outer_id, outer)
  end

  def test_remove_in_a_submodule_is_refused
    hostile = hostile_case(:submodule)
    assert_equal 0, wt("init", dir: hostile.main).first
    state = File.join(hostile.main, ".git", "unison")
    before = snapshot(state)

    code, out, err = wt("remove", ".", dir: hostile.dir)

    refute_match BACKTRACE, err
    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
    assert_equal before, snapshot(state)
    assert File.directory?(File.join(hostile.dir, ".git")) || File.file?(File.join(hostile.dir, ".git"))
  end
end
