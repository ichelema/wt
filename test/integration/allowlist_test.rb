# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"

class AllowlistTest < Minitest::Test
  include GitSandbox

  def setup
    @main = create_repo
  end

  def problems(*paths, from: @main)
    Wt::Allowlist.problems(paths, Wt::Repository.discover(from))
  end

  def test_untracked_context_files_are_valid
    commit_file(@main, "lib/code.rb")
    write_file(@main, "CLAUDE.md")
    write_file(@main, "handoff.md")
    write_file(@main, "memory/notes.md")
    write_file(@main, ".claude/skills/verify/SKILL.md")
    add_worktree(@main, File.join(@main, ".claude/worktrees/a"), "--detach")
    paths = %w[CLAUDE.md handoff.md memory .claude/skills]

    assert_empty problems(*paths)
    assert_same paths, Wt::Allowlist.validate!(paths, Wt::Repository.discover(@main))
  end

  def test_t30_path_that_contains_the_worktrees_directory_is_rejected
    write_file(@main, ".claude/skills/verify/SKILL.md")
    add_worktree(@main, File.join(@main, ".claude/worktrees/a"), "--detach")

    assert_equal [".claude: contains the worktree .claude/worktrees/a"], problems(".claude")
    assert_equal [".claude/worktrees: contains the worktree .claude/worktrees/a"], problems(".claude/worktrees")
    assert_equal [".claude/worktrees/a: contains the worktree .claude/worktrees/a"], problems(".claude/worktrees/a")
    assert_empty problems(".claude/skills", ".claude/rules", ".claude/work", ".claude/worktrees/ab")
    # A path inside a linked worktree would copy the files of that worktree into the others.
    assert_equal [".claude/worktrees/a/memory: is inside the worktree .claude/worktrees/a",
                  ".claude/worktrees/a/deep/notes.md: is inside the worktree .claude/worktrees/a"],
                 problems(".claude/worktrees/a/memory", ".claude/worktrees/a/deep/notes.md")

    error = assert_raises(Wt::Error) do
      Wt::Allowlist.validate!(%w[CLAUDE.md .claude], Wt::Repository.discover(@main))
    end
    assert_equal 20, error.exit_code
    assert_includes error.message, ".claude: contains the worktree .claude/worktrees/a"
  end

  def test_prunable_worktree_counts_and_worktree_outside_the_main_worktree_does_not
    add_worktree(@main, File.join(sandbox, "outside"), "--detach")
    FileUtils.rm_rf(add_worktree(@main, File.join(@main, "trees/gone"), "--detach"))

    assert_equal ["trees: contains the worktree trees/gone"], problems("trees")
    assert_empty problems("outside")
  end

  # The same path is shared in every worktree: in a linked worktree it can hold another worktree.
  def test_worktree_nested_in_a_linked_worktree_counts_from_every_worktree
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    nested = add_worktree(linked, File.join(linked, ".claude/worktrees/b"), "--detach")
    paths = [".claude", ".claude/skills", ".claude/worktrees/b/memory", "memory"]

    [@main, linked, nested].each do |from|
      assert_equal [".claude: contains the worktree #{nested}",
                    ".claude/worktrees/b/memory: is inside the worktree #{nested}"], problems(*paths, from:)
    end
  end

  def test_absolute_path_is_rejected
    write_file(@main, "CLAUDE.md")

    assert_equal ["/etc/hosts: is an absolute path", "#{@main}/CLAUDE.md: is an absolute path"],
                 problems("/etc/hosts", "#{@main}/CLAUDE.md")
  end

  def test_parent_segment_is_rejected
    assert_equal ["..: has a '..' segment", "../other: has a '..' segment", "memory/../../other: has a '..' segment",
                  "memory/..: has a '..' segment"],
                 problems("..", "../other", "memory/../../other", "memory/..")
    assert_empty problems("memory/..notes", "...")
  end

  def test_whole_repository_is_rejected
    assert_equal [".: is the whole repository", "./: is the whole repository", ": is the whole repository"],
                 problems(".", "./", "")
  end

  def test_git_segment_is_rejected_in_any_position_and_in_any_case
    paths = [".git", ".git/unison", "memory/.git", "memory/.git/config", ".GIT", "memory/.Git/x"]

    assert_equal paths.map { "#{it}: has a '.git' segment" }, problems(*paths)
    assert_empty problems(".github", ".gitignore", "memory/git")
  end

  def test_symlink_is_rejected_as_the_path_or_as_a_directory_above_it
    target = File.join(sandbox, "target")
    write_file(target, "notes.md")
    File.symlink(File.join(target, "notes.md"), File.join(@main, "link.md"))
    File.symlink(target, File.join(@main, "linkdir"))
    File.symlink("nowhere", File.join(@main, "dangling"))
    write_file(@main, "memory/notes.md")
    File.symlink("notes.md", File.join(@main, "memory/inner-link.md"))

    assert_equal ["link.md: is a symbolic link", "linkdir: is a symbolic link",
                  "linkdir/notes.md: is inside the symbolic link linkdir",
                  "linkdir/not/yet: is inside the symbolic link linkdir", "dangling: is a symbolic link",
                  "memory/inner-link.md: is a symbolic link"],
                 problems("link.md", "linkdir", "linkdir/notes.md", "linkdir/not/yet", "dangling",
                          "memory/inner-link.md")
    # The content of a directory is not inspected here: that is T25.
    assert_empty problems("memory")
  end

  def test_special_file_is_rejected_as_the_path_or_as_a_directory_above_it
    File.mkfifo(File.join(@main, "pipe"))
    write_file(@main, "regular.md")
    Dir.mkdir(File.join(@main, "directory"))

    assert_equal ["pipe: is a special file", "pipe/notes.md: is inside the special file pipe",
                  "pipe/not/yet: is inside the special file pipe"],
                 problems("pipe", "pipe/notes.md", "pipe/not/yet", "regular.md", "directory", "directory/pipe")
  end

  # Git lists nothing below a submodule or below a tracked file: only the entry itself is in the index.
  def test_path_below_a_submodule_or_a_tracked_file_is_rejected
    library = create_repo("library")
    commit_file(library, "memory/n.md")
    git(@main, "-c", "protocol.file.allow=always", "submodule", "add", "-q", library, "sub")
    commit_file(@main, "docs/tracked.md")
    commit_file(@main, "caf\xE9.md")

    assert_equal ["sub: is tracked by Git", "sub/memory: is inside sub, which is tracked by Git",
                  "sub/memory/n.md: is inside sub, which is tracked by Git",
                  "docs/tracked.md/below: is inside docs/tracked.md, which is tracked by Git"],
                 problems("sub", "sub/memory", "sub/memory/n.md", "docs/tracked.md/below", "docs/other", "subx/memory",
                          "café.md/below")
  end

  def test_path_tracked_by_git_and_directory_with_tracked_files_are_rejected
    commit_file(@main, "CLAUDE.md")
    commit_file(@main, "docs/deep/guide.md")
    write_file(@main, "docs/untracked.md")
    write_file(@main, "staged.md")
    git(@main, "add", "staged.md")

    assert_equal ["CLAUDE.md: is tracked by Git", "docs: contains files tracked by Git",
                  "docs/deep: contains files tracked by Git", "staged.md: is tracked by Git"],
                 problems("CLAUDE.md", "docs", "docs/deep", "staged.md", "docs/untracked.md", "doc")
  end

  def test_name_with_glob_characters_is_not_read_as_a_pattern
    commit_file(@main, "aXb")
    write_file(@main, "a*b")
    commit_file(@main, "tracked[1]*")

    assert_equal ["tracked[1]*: is tracked by Git"], problems("a*b", "*", "tracked[1]*", "a?b")
  end

  def test_path_that_does_not_exist_yet_is_valid
    assert_empty problems("handoff.md", "memory", "not/yet/there")
  end

  def test_rules_apply_to_the_main_worktree_also_from_a_linked_worktree
    commit_file(@main, "tracked-in-main.md")
    linked = add_worktree(@main, File.join(@main, ".claude/worktrees/a"), "-b", "other")
    git(linked, "rm", "-q", "tracked-in-main.md")
    git(linked, "commit", "-q", "-m", "remove the file")
    commit_file(linked, "tracked-in-linked.md")
    File.symlink("target", File.join(@main, "link-in-main"))
    File.symlink("target", File.join(linked, "link-in-linked"))
    paths = %w[tracked-in-main.md tracked-in-linked.md link-in-main link-in-linked .claude memory]
    expected = ["tracked-in-main.md: is tracked by Git", "link-in-main: is a symbolic link",
                ".claude: contains the worktree .claude/worktrees/a"]

    assert_equal expected, problems(*paths)
    assert_equal expected, problems(*paths, from: linked)
  end

  def test_every_problem_is_reported_with_its_path
    commit_file(@main, "CLAUDE.md")
    paths = ["CLAUDE.md", "memory", "/abs", "../up"]

    error = assert_raises(Wt::Error) { Wt::Allowlist.validate!(paths, Wt::Repository.discover(@main)) }

    assert_equal 20, error.exit_code
    assert_equal "invalid paths in the allowlist:\n  CLAUDE.md: is tracked by Git\n  " \
                 "/abs: is an absolute path\n  ../up: has a '..' segment", error.message
  end

  def test_validation_does_not_write_files_or_the_git_index
    commit_file(@main, "CLAUDE.md")
    write_file(@main, "memory/notes.md")
    write_file(@main, "modified.md", "old")
    git(@main, "add", "modified.md")
    write_file(@main, "modified.md", "new content")
    File.symlink("memory", File.join(@main, "link"))
    add_worktree(@main, File.join(@main, ".claude/worktrees/a"), "--detach")
    paths = ["CLAUDE.md", "memory", "modified.md", "link", ".claude", "not-yet", "/abs", "..", ".git", "."]
    repository = Wt::Repository.discover(@main)
    # git status may refresh the index: it runs before the first snapshot and after the second.
    status = git(@main, "status", "--porcelain", "-z")
    before = snapshot(@main)

    assert_equal 8, Wt::Allowlist.problems(paths, repository).size
    assert_raises(Wt::Error) { Wt::Allowlist.validate!(paths, repository) }

    assert_equal before, snapshot(@main)
    assert_equal status, git(@main, "status", "--porcelain", "-z")
  end

  def test_failure_of_git_ls_files_is_an_error_not_a_valid_path
    repository = Wt::Repository.discover(@main)
    File.write(File.join(@main, ".git/index"), "not an index")

    error = assert_raises(Wt::Error) { Wt::Allowlist.problems(["memory"], repository) }

    assert_match(/\Acannot list the files tracked by Git in #{Regexp.escape(@main)} \(.+\)\z/, error.message)
  end
end
