# frozen_string_literal: true

require "test_helper"

# The names of the files that a synchronization changed (ICH-809), from the manifests of the two replicas.
class ManifestTest < Minitest::Test
  FILE = ["file", "a" * 64, 0o644].freeze
  OTHER = ["file", "b" * 64, 0o644].freeze
  LINK = ["link", "target"].freeze
  FOLDER = ["directory", 0o755].freeze

  # The changes when the worktree brings +worktree+ to a hub that holds +hub+.
  def changes(hub, worktree, after = [worktree, worktree]) = Wt::Manifest.changes([hub, worktree], after)

  def test_files_and_links
    assert_equal({"m/a" => "create"}, changes({}, {"m/a" => FILE}))
    assert_equal({"m/a" => "delete"}, changes({"m/a" => FILE}, {}))
    assert_equal({"m/a" => "update"}, changes({"m/a" => FILE}, {"m/a" => OTHER}))
    assert_equal({"m/a" => "update"}, changes({"m/a" => FILE}, {"m/a" => LINK}))
    assert_empty changes({"m/a" => FILE}, {"m/a" => FILE})
    # A conflict: the two replicas are not the same after the run.
    assert_empty changes({"m/a" => FILE}, {"m/a" => OTHER}, [{"m/a" => FILE}, {"m/a" => OTHER}])
  end

  # A directory says nothing that the names below it do not say.
  def test_directories
    assert_equal({"m/d/a" => "create"}, changes({}, {"m/d" => FOLDER, "m/d/a" => FILE}))
    assert_equal({"m/d/a" => "delete"}, changes({"m/d" => FOLDER, "m/d/a" => FILE}, {}))
    assert_equal({"m/d/e" => "create"}, changes({}, {"m/d" => FOLDER, "m/d/e" => FOLDER}))
    assert_equal({"m/d" => "delete"}, changes({"m/d" => FOLDER}, {}))
    assert_equal({"m/d" => "update"}, changes({"m/d" => FOLDER, "m/d/a" => FILE}, {"m/d" => ["directory", 0o700], "m/d/a" => FILE}))
  end

  # Finding #4 of the review of PR #21: the file is gone, or new, whatever took or left its place.
  def test_a_file_and_a_directory_with_the_same_name
    [FILE, LINK].each do |entry|
      file = {"m/x" => entry}
      folder = {"m/x" => FOLDER, "m/x/a" => FILE}

      assert_equal({"m/x" => "delete", "m/x/a" => "create"}, changes(file, folder))
      assert_equal({"m/x" => "create", "m/x/a" => "delete"}, changes(folder, file))
      assert_equal({"m/x" => "delete"}, changes(file, {"m/x" => FOLDER}))
      assert_equal({"m/x" => "create"}, changes({"m/x" => FOLDER}, file))
    end
  end
end
