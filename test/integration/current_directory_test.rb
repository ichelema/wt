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
    code, out, err = wt_in_a_removed_directory(File.join(sandbox, "removed"), "init")

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot initialize wt: No such file or directory.*\n\z/, err)
  end

  def test_doctor_reports_a_removed_current_directory_as_a_failed_check
    code, out, err = wt_in_a_removed_directory(File.join(sandbox, "removed"), "doctor")

    assert_equal [20, ""], [code, err]
    assert_match(/^failed   repository: No such file or directory/, out.lines.last)

    code, out, err = wt_in_a_removed_directory(File.join(sandbox, "removed"), "doctor", "--json")
    report = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    refute report["ok"]
    assert_equal %w[repository failed], report["checks"].last.values_at("name", "status")
  end
end
