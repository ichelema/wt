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
    # No check that needs the repository runs after it: only the two that do not depend on it.
    lines = out.lines.drop_while { !it.start_with?("failed   repository") }
    assert_match(/\Afailed   repository: No such file or directory/, lines.first)
    assert_equal ["claude hooks", "wt"], lines.drop(1).map { it.split(" ", 2)[1].split(":").first }

    code, out, err = wt_in_a_removed_directory(File.join(sandbox, "removed"), "doctor", "--json")
    report = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    refute report["ok"]
    names = report["checks"].map { it["name"] }
    assert_equal ["repository", "claude hooks", "wt"], names.drop(names.index("repository"))
    assert_equal "failed", report["checks"].find { it["name"] == "repository" }["status"]
  end
end
