# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# A worktree can be removed while a shell or an agent is still inside it.
class CurrentDirectoryTest < Minitest::Test
  include GitSandbox
  include WtCommand

  def test_init_reports_a_removed_current_directory_with_one_line_and_20
    code, out, err = wt_in_a_removed_directory("init")

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot initialize wt: No such file or directory.*\n\z/, err)
  end

  def test_doctor_reports_a_removed_current_directory_as_a_failed_check
    code, out, err = wt_in_a_removed_directory("doctor")

    assert_equal [20, ""], [code, err]
    assert_match(/^failed   repository: No such file or directory/, out.lines.last)

    code, out, err = wt_in_a_removed_directory("doctor", "--json")
    report = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    refute report["ok"]
    assert_equal %w[repository failed], report["checks"].last.values_at("name", "status")
  end

  private

  # The shell removes its own directory, then becomes wt. Without Bundler: it needs the directory too.
  def wt_in_a_removed_directory(*args)
    dir = Dir.mktmpdir("removed", sandbox)
    command = ["sh", "-c", 'cd "$1" && rmdir "$1" && shift && exec "$@"', "sh", dir,
               RbConfig.ruby, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "wt"), *args]
    stdout, stderr, status = unbundled { Open3.capture3(*command) }
    [status.exitstatus, stdout, stderr]
  end

  def unbundled(&block)
    defined?(Bundler) ? Bundler.with_unbundled_env(&block) : block.call
  end
end
