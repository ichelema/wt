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
