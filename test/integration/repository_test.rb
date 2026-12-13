# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"

class RepositoryTest < Minitest::Test
  include GitSandbox

  def test_main_and_linked_worktree_find_the_same_main_worktree_and_git_common_dir
    main = create_repo
    commit_file(main, "sub/file.txt")
    linked = add_worktree(main, File.join(sandbox, "linked"), "--detach")

    { main => main, File.join(main, "sub") => main, linked => linked, File.join(linked, "sub") => linked }
      .each do |dir, toplevel|
      repository = Wt::Repository.discover(dir)

      assert_equal toplevel, repository.toplevel, dir
      assert_equal main, repository.main_worktree, dir
      assert_equal File.join(main, ".git"), repository.git_common_dir, dir
      assert_equal File.join(main, ".git/unison"), repository.state_dir, dir
      assert_equal File.join(main, ".git/unison/config.yml"), repository.config_path, dir
      assert_equal [main, linked], repository.worktrees.map(&:path), dir
      assert_equal [linked], repository.linked_worktrees.map(&:path), dir
    end
  end

  def test_discover_starts_from_the_current_directory_by_default
    main = create_repo
    linked = add_worktree(main, File.join(sandbox, "linked"), "--detach")

    repository = Dir.chdir(linked) { Wt::Repository.discover }

    assert_equal linked, repository.toplevel
    assert_equal main, repository.main_worktree
  end

  def test_paths_are_canonical_when_the_directory_is_reached_through_a_symlink
    main = create_repo
    link = File.join(sandbox, "link")
    File.symlink(main, link)

    repository = Wt::Repository.discover(link)

    assert_equal main, repository.toplevel
    assert_equal main, repository.main_worktree
    assert_equal File.join(main, ".git"), repository.git_common_dir
  end

  def test_worktree_path_recorded_through_a_symlink_is_canonical
    main = create_repo
    # Git keeps the path that it recorded: here the directory above the worktree becomes a symlink later.
    add_worktree(main, File.join(sandbox, "trees/linked"), "--detach")
    FileUtils.mv(File.join(sandbox, "trees"), File.join(sandbox, "real trees"))
    File.symlink(File.join(sandbox, "real trees"), File.join(sandbox, "trees"))

    assert_equal [main, File.join(sandbox, "real trees/linked")], Wt::Repository.discover(main).worktrees.map(&:path)
  end

  def test_git_runs_in_the_main_worktree_unless_told_otherwise
    main = create_repo
    linked = add_worktree(main, File.join(sandbox, "linked"), "--detach")
    repository = Wt::Repository.discover(linked)

    assert_equal "#{main}\n", repository.git("rev-parse", "--show-toplevel").stdout
    assert_equal "#{linked}\n", repository.git("rev-parse", "--show-toplevel", chdir: linked).stdout
    refute_predicate repository.git("rev-parse", "--verify", "--quiet", "refs/heads/missing"), :success?
  end

  def test_t18_spaces_unicode_newline_moved_and_prunable_worktrees
    main = create_repo("main repo ü")
    spaces = add_worktree(main, File.join(sandbox, "with two spaces"), "--detach")
    unicode = add_worktree(main, File.join(sandbox, "ünïcødé 日本語"), "-b", "feature/ü")
    newline = add_worktree(main, File.join(sandbox, "new\nline"), "--detach")
    old_path = add_worktree(main, File.join(sandbox, "before the move"), "--detach")
    moved = File.join(sandbox, "after the move ü")
    git(main, "worktree", "move", old_path, moved)
    deleted = add_worktree(main, File.join(sandbox, "deleted"), "--detach")
    FileUtils.rm_rf(deleted)
    unlinked = add_worktree(main, File.join(sandbox, "without its git file"), "--detach")
    File.delete(File.join(unlinked, ".git"))
    locked = add_worktree(main, File.join(sandbox, "locked and deleted"), "--detach")
    git(main, "worktree", "lock", "--reason", "two\nlines", locked)
    FileUtils.rm_rf(locked)
    head = git(main, "rev-parse", "HEAD").chomp

    [main, spaces, unicode, newline, moved].each do |dir|
      repository = Wt::Repository.discover(dir)
      worktrees = repository.worktrees.to_h { [it.path, it] }

      assert_equal dir, repository.toplevel
      assert_equal main, repository.main_worktree
      assert_equal main, repository.worktrees.first.path
      assert_equal [main, spaces, unicode, newline, moved, deleted, unlinked, locked].sort, worktrees.keys.sort
      assert_equal [main, spaces, unicode, newline, moved].sort, repository.usable_worktrees.map(&:path).sort

      assert_equal Wt::Repository::Worktree.new(path: main, head:, branch: "refs/heads/main", detached: false,
                                                locked: false, prunable: false), worktrees[main]
      assert_equal Wt::Repository::Worktree.new(path: unicode, head:, branch: "refs/heads/feature/ü",
                                                detached: false, locked: false, prunable: false), worktrees[unicode]
      assert_equal Wt::Repository::Worktree.new(path: newline, head:, branch: nil, detached: true,
                                                locked: false, prunable: false), worktrees[newline]
      assert_predicate worktrees[moved], :usable?

      assert worktrees[deleted].prunable
      refute worktrees[deleted].locked
      refute_predicate worktrees[deleted], :usable?

      # Prunable with the directory still there: the file that links it to the repository is gone.
      assert worktrees[unlinked].prunable
      refute_predicate worktrees[unlinked], :usable?

      # Git does not call it prunable: only the missing directory tells that it cannot be used.
      assert worktrees[locked].locked
      refute worktrees[locked].prunable
      refute_predicate worktrees[locked], :usable?
    end
  end

  # A canned runner: what the parser accepts does not depend on the names that the file system accepts.
  def test_worktree_list_parsing_is_nul_safe_and_keeps_bytes_that_are_not_utf8
    dir = sandbox
    list = "worktree #{dir}\0HEAD #{'a' * 40}\0branch refs/heads/main\0\0" \
           "worktree /gone/caf\xE9 x\ny\0HEAD #{'b' * 40}\0detached\0locked\0prunable gitdir file\npoints nowhere\0\0"
    runner = Object.new
    runner.define_singleton_method(:run) do |*command, **|
      Wt::Runner::Result.new(stdout: command.include?("list") ? list : "#{dir}\n", stderr: "", status: 0)
    end

    # A usable worktree has the .git that links it to Git.
    Dir.mkdir(File.join(dir, ".git"))
    repository = Wt::Repository.discover(dir, runner:)

    assert_same runner, repository.runner
    assert_equal 2, repository.worktrees.size
    assert_equal Wt::Repository::Worktree.new(path: "/gone/caf\xE9 x\ny", head: "b" * 40, branch: nil, detached: true,
                                              locked: true, prunable: true), repository.worktrees.last
    assert_equal [dir], repository.usable_worktrees.map(&:path)
  end

  def test_bare_repository_is_rejected_also_from_one_of_its_worktrees
    bare = File.join(sandbox, "bare.git")
    git(sandbox, "clone", "-q", "--bare", create_repo, bare)
    linked = add_worktree(bare, File.join(sandbox, "linked to bare"), "--detach")

    [bare, linked].each do |dir|
      error = assert_raises(Wt::Error) { Wt::Repository.discover(dir) }

      assert_equal "bare Git repositories are not supported: #{dir}", error.message
      assert_equal 20, error.exit_code
    end
  end

  def test_directory_outside_a_git_repository_is_rejected
    create_repo
    plain = File.join(sandbox, "plain dir")
    Dir.mkdir(plain)

    error = assert_raises(Wt::Error) { Wt::Repository.discover(plain) }

    assert_match(/\Anot a Git repository: #{Regexp.escape(plain)} \(fatal: .+\)\z/, error.message)
    assert_equal 20, error.exit_code
  end

  def test_directory_inside_the_git_directory_is_rejected
    git_dir = File.join(create_repo, ".git")

    error = assert_raises(Wt::Error) { Wt::Repository.discover(git_dir) }

    assert_match(/\Anot inside a Git worktree: #{Regexp.escape(git_dir)} \(fatal: .+\)\z/, error.message)
    assert_equal 20, error.exit_code
  end

  # The reason of Git is part of the message: "not a Git repository" alone would be misleading here.
  def test_failure_of_git_is_reported_with_the_reason_that_git_gives
    main = create_repo
    File.write(File.join(main, ".git", "config"), "[core\n")

    error = assert_raises(Wt::Error) { Wt::Repository.discover(main) }

    assert_match(/\Anot a Git repository: #{Regexp.escape(main)} \(fatal: .*config.*\)\z/, error.message)
  end

  # In these layouts the first entry of the worktree list is not the main worktree.
  def test_layouts_where_git_lists_another_directory_as_the_main_worktree_are_rejected
    separate = File.join(sandbox, "separate")
    git(sandbox, "init", "-q", "-b", "main", "--separate-git-dir", File.join(sandbox, "separate.gitdir"), separate)
    git(separate, "commit", "-q", "--allow-empty", "-m", "initial commit")
    linked = add_worktree(separate, File.join(sandbox, "linked to separate"), "--detach")
    superproject = create_repo("super")
    git(superproject, "-c", "protocol.file.allow=always", "submodule", "add", "-q", create_repo("library"), "sub")
    real = create_repo("real")
    symlinked = File.join(sandbox, "symlinked")
    Dir.mkdir(symlinked)
    File.symlink(File.join(real, ".git"), File.join(symlinked, ".git"))

    { separate => "Git does not list #{separate} among the worktrees of its repository",
      linked => "unsupported repository layout: #{separate}.gitdir is a Git directory, not the main worktree",
      File.join(superproject, "sub") => "Git does not list #{superproject}/sub among the worktrees of its repository",
      symlinked => "Git does not list #{symlinked} among the worktrees of its repository" }.each do |dir, message|
      error = assert_raises(Wt::Error, dir) { Wt::Repository.discover(dir) }

      assert_includes error.message, message
      assert_equal 20, error.exit_code
    end
    assert_equal real, Wt::Repository.discover(real).main_worktree
  end

  # A worktree moved without `git worktree move` is still listed at its old path.
  def test_worktree_moved_by_hand_is_rejected_until_git_lists_it_again
    main = create_repo
    old_path = add_worktree(main, File.join(sandbox, "old place"), "--detach")
    new_path = File.join(sandbox, "new place")
    FileUtils.mv(old_path, new_path)

    error = assert_raises(Wt::Error) { Wt::Repository.discover(new_path) }

    assert_equal "Git does not list #{new_path} among the worktrees of its repository", error.message
    git(new_path, "worktree", "repair")

    assert_equal [main, new_path], Wt::Repository.discover(new_path).usable_worktrees.map(&:path)
  end

  def test_missing_directory_is_rejected
    missing = File.join(sandbox, "missing")

    error = assert_raises(Wt::Error) { Wt::Repository.discover(missing) }

    assert_equal "#{missing}: no such directory", error.message
  end
end
