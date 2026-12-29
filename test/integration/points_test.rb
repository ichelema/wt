# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# The points of wt_points.rb stop only a wt that was built for the tests (ICH-844): exe/wt and the binary that
# is distributed ignore the same variables.
class PointsTest < Minitest::Test
  include GitSandbox
  include WtCommand

  A = "memory/a.md"
  LINES = (1..9).map { "line #{it}\n" }.freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    write_file(@main, A, LINES.join)
    assert_equal 0, wt("sync", "--all", dir: @main).first
    @pause = File.join(sandbox, "pause")
    Dir.mkdir(@pause)
  end

  # A clean merge: wt sync runs the merge helper.
  def diverge
    write_file(@main, A, ["hub\n", *LINES.drop(1)].join)
    write_file(@tree, A, [*LINES.take(8), "worktree\n"].join)
  end

  def stop = {"WT_TEST_POINTS" => JSON.generate([{at: "pairs.synchronize", raise: "stopped"}]), "WT_TEST_FIRED" => File.join(sandbox, "fired")}

  def change = {"WT_TEST_CHANGE_FILE" => File.join(@tree, A), "WT_TEST_CHANGE_AT" => "merge"}

  def pause = {"WT_TEST_PAUSE_DIR" => @pause, "WT_TEST_PAUSE_AT" => "merge", "WT_TEST_PAUSE_PATH" => A}

  def test_wt_ignores_the_points
    diverge
    code, out, err = wt("sync", dir: @tree, env: {**stop, **change, **pause})

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    [@main, @tree].each { assert_equal ["hub\n", *LINES[1..7], "worktree\n"].join, File.read(File.join(it, A)), it }
    refute_path_exists File.join(sandbox, "fired")
    assert_empty Dir.children(@pause)
  end

  # The test above proves something only when the same variables stop a wt that has the points.
  def test_the_same_variables_stop_a_wt_with_the_points
    diverge
    code, _, err = run_clean(*points_command("sync"), dir: @tree, env: stop)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_equal "0\n", File.read(File.join(sandbox, "fired"))
    assert_equal 11, run_clean(*points_command("sync"), dir: @tree, env: change).first
    # Released before it starts, so that nothing waits.
    File.write(File.join(@pause, "release"), "")
    diverge
    run_clean(*points_command("sync"), dir: @tree, env: pause)

    assert_includes Dir.children(@pause), "paused"
  end

  def test_the_gem_has_no_points
    files = Dir.glob(["lib/**/*.rb", "exe/*"], base: ROOT)

    refute_empty files
    assert_empty(files.select { File.read(File.join(ROOT, it)).include?("WT_TEST_") })
  end

  # What stops the suite before its first test.
  def test_a_binary_in_the_place_of_the_other_is_refused
    plain, points = {"plain" => "code", "points" => "code #{Native::MARK} code"}.map do |name, content|
      File.join(sandbox, name).tap { |file| File.write(file, content, perm: 0o755) }
    end

    assert_nil Native.problem(plain)
    assert_nil Native.problem(points, points: true)
    assert_equal "#{points} has the points of test/support/wt_points.rb", Native.problem(points)
    assert_equal "#{plain} has no points of test/support/wt_points.rb", Native.problem(plain, points: true)
    assert_equal "#{sandbox}/none is not an executable file", Native.problem(File.join(sandbox, "none"))
    [plain, points].each { File.utime(Time.at(0), Time.at(0), it) }

    assert_match(/ is older than .*: compile it again\z/, Native.problem(plain))
    assert_match(/ is older than .*: compile it again\z/, Native.problem(points, points: true))
  end
end
