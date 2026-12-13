# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# Git sets GIT_DIR and its companions for a hook, an alias and `git rebase --exec`.
# GitSandbox removes them from the test process: these tests put them back for wt alone.
class GitEnvironmentTest < Minitest::Test
  include GitSandbox
  include WtCommand

  def setup
    @main = create_repo
    commit_file(@main, "CLAUDE.md")
    @linked = add_worktree(@main, File.join(sandbox, "linked"), "-b", "other")
    git(@linked, "rm", "-q", "CLAUDE.md")
    git(@linked, "commit", "-q", "-m", "remove the file")
    @linked_git_dir = git(@linked, "rev-parse", "--absolute-git-dir").chomp
  end

  def test_inherited_git_variables_do_not_hide_a_path_that_the_main_worktree_tracks
    rejected = [20, "", "wt: invalid paths in the allowlist:\n  CLAUDE.md: is tracked by Git\n"]

    [{ "GIT_DIR" => @linked_git_dir },
     { "GIT_INDEX_FILE" => File.join(@linked_git_dir, "index") },
     { "GIT_DIR" => @linked_git_dir, "GIT_WORK_TREE" => @linked, "GIT_PREFIX" => "sub/" }].each do |env|
      assert_equal rejected, wt("init", dir: @linked, env:), env.inspect
      assert_equal rejected, wt("init", dir: @main, env:), env.inspect
      refute_path_exists File.join(@main, ".git", "unison")
    end
  end

  # The main worktree tracks CLAUDE.md: the allowlist holds memory alone.
  def test_sync_synchronizes_the_worktree_of_the_current_directory_with_inherited_git_variables
    state = File.join(@main, ".git", "unison")
    FileUtils.mkdir_p(state)
    File.write(File.join(state, "config.yml"), "version: 1\npaths:\n  - memory\n")
    assert_equal 0, wt("init", dir: @main).first
    tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    # Without a commit: the commit of create_repo starts the automatic maintenance of Git in the
    # background, which may still change .git/objects while the test reads it.
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)
    before = snapshot(other)

    [{ "GIT_DIR" => @linked_git_dir },
     { "GIT_INDEX_FILE" => File.join(@linked_git_dir, "index") },
     { "GIT_DIR" => @linked_git_dir, "GIT_WORK_TREE" => @linked, "GIT_PREFIX" => "sub/" },
     { "GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other }].each_with_index do |env, index|
      write_file(@main, "memory/#{index}.md", "#{index}\n")

      code, out, err = wt("sync", dir: tree, env:)

      assert_equal [0, ""], [code, err], env.inspect
      assert_includes out, "[OK] #{tree}: synchronization complete\n", env.inspect
      assert_equal "#{index}\n", File.read(File.join(tree, "memory/#{index}.md")), env.inspect
    end
    refute_path_exists File.join(@linked, "memory")
    refute_path_exists File.join(@linked_git_dir, "wt-pair-id")
    assert_equal before, snapshot(other)
  end

  def test_doctor_finds_the_main_worktree_with_inherited_git_variables
    code, out, = wt("doctor", dir: @linked, env: { "GIT_DIR" => @linked_git_dir })

    assert_equal 20, code
    assert_includes out, "ok       repository: main worktree #{@main}, Git directory #{File.join(@main, '.git')}\n"
  end

  def test_the_list_of_variables_covers_the_installed_git
    assert_empty git(@main, "rev-parse", "--local-env-vars").split - Wt::Runner::GIT_LOCAL_ENV.keys
  end

  def test_an_explicit_variable_of_the_caller_still_reaches_the_program
    result = Wt::Runner.new.run("sh", "-c", 'printf %s "$GIT_DIR"', env: { "GIT_DIR" => "explicit" })

    assert_equal "explicit", result.stdout
  end
end
