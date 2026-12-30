# frozen_string_literal: true

require "test_helper"
require "shellwords"
require "support/git_sandbox"
require "support/wt_command"

# test/support/native_check.sh, the last check of the binary before release.yml publishes it: the wt of the suite
# passes it, and a wt that breaks one of its promises does not (ICH-845).
class NativeCheckTest < Minitest::Test
  include GitSandbox
  include WtCommand

  SCRIPT = File.join(ROOT, "test/support/native_check.sh")

  def test_the_wt_of_the_suite_passes
    status, out, err = check("")

    assert_equal [0, ""], [status, err]
    assert_includes out, "PASS: "
  end

  # An alias of Git and `git rebase -x` run in a worktree pass GIT_DIR on: the check must not commit there.
  def test_an_inherited_git_directory_is_left_alone
    other = create_repo("other")
    before = snapshot(other)
    status, _, err = check("", "GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other,
      "GIT_INDEX_FILE" => File.join(other, ".git", "index"))

    assert_equal [0, ""], [status, err]
    assert_equal before, snapshot(other)
  end

  def test_a_hook_that_lets_every_removal_run_fails
    assert_fails "the hook did not find the worktree inside the other one (0)", '[ "$1" = hook ] && exit 0'
  end

  # An error of the hook has the exit status of a block.
  def test_a_hook_that_stops_with_an_error_fails
    assert_fails "the hook stopped the removal of a worktree with nothing inside (2)", '[ "$1" = hook ] && exit 2'
  end

  def test_a_hook_that_stops_the_removal_for_another_reason_fails
    # The second call of the hook is the one with the worktree inside.
    script = %([ "$1" = hook ] && { [ -e "$HOME/called" ] && echo boom && exit 2; touch "$HOME/called"; })
    assert_fails "the hook did not find the worktree inside the other one (2): boom", script
  end

  def test_a_sync_that_does_not_merge_fails
    assert_fails "wt sync did not merge the two changes in", '[ "$1" = sync ] && exit 0'
  end

  private

  def assert_fails(reason, script)
    status, _, err = check(script)

    assert_equal 1, status
    assert_includes err, "FAIL: #{reason}"
  end

  # Runs the check on a wt that runs the shell code +script+, then the wt of the suite. The PATH also has
  # the programs of the system, which the check needs.
  def check(script, env = {})
    wt = File.join(sandbox, "wt")
    File.write(wt, "#!/bin/sh\n#{script}\nexec #{Shellwords.join(wt_command)} \"$@\"\n", perm: 0o755)
    run_clean("bash", SCRIPT, wt, dir: sandbox, env: {"PATH" => "#{clean_path}:/usr/bin:/bin", **env})
  end
end
