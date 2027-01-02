# frozen_string_literal: true

require "test_helper"

# The entries of a replica, and the names of the files that a synchronization changed (ICH-809), from the
# manifests of the two replicas.
class ManifestTest < Minitest::Test
  FILE = ["file", "a" * 64, 0o644].freeze
  OTHER = ["file", "b" * 64, 0o644].freeze
  LINK = ["link", "target"].freeze
  FOLDER = ["directory", 0o755].freeze

  # The changes when the worktree brings +worktree+ to a hub that holds +hub+, and Unison transferred the paths of +only+.
  def changes(hub, worktree, after = [worktree, worktree], only: nil)
    Wt::Manifest.changes([hub, worktree], after) { only.nil? || only.include?(it) }
  end

  # wt reads a file up to WHOLE in one piece, and a larger one in many.
  def test_the_entries_of_a_replica
    Dir.mktmpdir do |root|
      Dir.mkdir(File.join(root, "m"), 0o750)
      contents = [0, 1, Wt::Manifest::WHOLE, Wt::Manifest::WHOLE + 1].to_h { ["m/#{it}", ("\xff\0\r\n" * (it / 4 + 1)).b[0, it]] }
      contents.each { |path, content| File.binwrite(File.join(root, path), content, perm: 0o640) }
      File.symlink("nowhere", File.join(root, "m/link"))
      File.mkfifo(File.join(root, "m/pipe"), 0o600)
      files = contents.transform_values { ["file", Digest::SHA256.hexdigest(it)] }
      others = {"m" => ["directory"], "m/link" => ["link", "nowhere"], "m/pipe" => ["other"]}

      assert_equal files.merge(others), Wt::Manifest.of(root, ["m", "missing"])
      assert_equal files.transform_values { ["file"] }.merge(others), Wt::Manifest.names(root, ["m"])

      modes = {"m" => [0o750], "m/link" => [], "m/pipe" => [0o600]}
      states = files.merge(others).to_h { |path, entry| [path, entry + modes.fetch(path, [0o640])] }
      assert_equal states, Wt::Manifest.states(root, ["m"])
      assert_equal files.merge(others), states.transform_values { Wt::Manifest.content(it) }

      # The names that Git gives to the contents: git hash-object.
      names = contents.merge("m/link" => "nowhere").transform_values { Digest::SHA1.hexdigest("blob #{it.bytesize}\0".b + it) }

      assert_equal [states, names], Wt::Manifest.states_and_blobs(root, ["m"])
    end
  end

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

  # What Unison did not transfer is the work of an agent (ICH-894), and says nothing of the directory above it.
  def test_only_what_unison_transferred
    closed = {"m/d" => ["directory", 0o700]}
    before = [{"m/d" => FOLDER, "m/d/gone" => FILE}, closed]

    assert_equal({"m/d/gone" => "delete"}, changes(*before, [closed, closed]))
    assert_equal({"m/d" => "update"}, changes(*before, [closed, closed], only: ["m/d"]))
    assert_empty changes(*before, [closed, closed], only: [])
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
