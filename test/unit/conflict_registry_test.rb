# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The registry of the conflicts without Unison: the errors of a write keep their text whatever bytes
# the paths hold (finding #3 of PR #9).
class ConflictRegistryTest < Minitest::Test
  Repository = Data.define(:state_dir, :main_worktree)

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-registry"))
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  # A replica file that wt cannot read while it copies it: the error names a path of bytes that are
  # not ASCII, and the message of the registry is UTF-8 text. One error of the pair, never an
  # Encoding::CompatibilityError.
  [["non_ascii", "café ñ"], ["not_utf8", "caf\xE9".b]].each do |name, folder|
    define_method(:"test_an_unreadable_replica_in_a_#{name}_repository_is_an_error_of_the_pair") do
      root = File.join(@dir.b, folder.b).force_encoding(Encoding::UTF_8)
      hub = File.join(root, "hub")
      tree = File.join(root, "tree")
      [File.join(root, "state", "conflicts"), File.join(hub, "memory"), File.join(tree, "memory")].each { FileUtils.mkdir_p(it) }
      File.write(File.join(hub, "memory", "a.md"), "hub\n")
      File.write(File.join(tree, "memory", "a.md"), "tree\n")
      File.chmod(0o000, File.join(tree, "memory", "a.md"))
      registry = Wt::ConflictRegistry.new(Repository.new(state_dir: File.join(root, "state"), main_worktree: hub))
      pair = Wt::Pairs::Pair.new(id: "0123456789abcdef", worktree: tree, dir: File.join(root, "pair"))

      ids, failures = registry.update(pair, conflicts: [["memory/a.md", "contents changed on both sides"]], errors: [],
        paths: ["memory"])

      assert_equal [nil], ids
      assert_equal 1, failures.size
      path, message = failures.first
      assert_equal "memory/a.md", path
      # Text keeps the bytes of the paths, as every message of wt: the JSON output scrubs them.
      assert_equal Encoding::UTF_8, message.encoding
      assert_match(/\Acannot record the conflict in .*: Permission denied/n, message.b)
      assert_empty Dir.children(File.join(root, "state", "conflicts"))
    end
  end

  MERGE = "merge conflict"
  COPIES = %w[base candidate].freeze
  PATH = "memory/a.md"

  # A registry, a pair and its two replicas with +PATH+, for the records of the merge helper (ICH-740).
  def merge_setup
    @hub = File.join(@dir, "hub")
    @tree = File.join(@dir, "tree")
    [File.join(@dir, "state", "conflicts"), File.join(@hub, "memory"), File.join(@tree, "memory"), File.join(@dir, "run")].each do
      FileUtils.mkdir_p(it)
    end
    File.write(File.join(@hub, PATH), "hub\n")
    File.write(File.join(@tree, PATH), "worktree\n")
    @registry = Wt::ConflictRegistry.new(Repository.new(state_dir: File.join(@dir, "state"), main_worktree: @hub))
    @merge_pair = Wt::Pairs::Pair.new(id: "0123456789abcdef", worktree: @tree, dir: File.join(@dir, "pair"))
  end

  # A record of the helper that read the replicas as they are now, with copies of +base+ and +candidate+.
  def merge_record(kind: MERGE, base: nil, candidate: nil, hub: File.read(File.join(@hub, PATH)))
    folder = Dir.mktmpdir("record", File.join(@dir, "run"))
    copy = ->(name, content) { File.join(folder, name).tap { File.write(it, content) } if content }
    Wt::MergeRun::Record.new(path: PATH, kind:, hub: sha(hub), worktree: sha(File.read(File.join(@tree, PATH))),
      base: copy.call("base", base), candidate: copy.call("candidate", candidate))
  end

  def sha(content) = Digest::SHA256.hexdigest(content)

  def only(snapshots)
    assert_equal 1, snapshots.size

    snapshots.first
  end

  def merge_update(record, kind: record&.kind || MERGE)
    ids, failures = @registry.update(@merge_pair, conflicts: [[PATH, kind]], errors: [], paths: ["memory"],
      records: record ? {PATH.b => record} : {})

    assert_empty failures
    ids.first
  end

  def merge_metadata(id) = JSON.parse(File.read(File.join(@dir, "state", "conflicts", id, "metadata.json")))

  def kept(id, sha) = File.read(File.join(@dir, "state", "conflicts", id, "files", sha))

  def test_a_conflict_of_the_helper_keeps_the_base_and_the_candidate
    merge_setup
    id = merge_update(merge_record(base: "base\n", candidate: "<<<<<<< hub\n"))
    data = merge_metadata(id)
    snapshot = only(data["snapshots"])

    assert_equal [MERGE, {"available" => true}], data.values_at("kind", "base")
    assert_equal [{"size" => 5, "sha256" => sha("base\n")}, {"size" => 12, "sha256" => sha("<<<<<<< hub\n")}],
      snapshot.values_at("base", "candidate")
    assert_equal ["base\n", "<<<<<<< hub\n"], [kept(id, sha("base\n")), kept(id, sha("<<<<<<< hub\n"))]
    assert_equal [sha("hub\n"), sha("worktree\n")], snapshot.values_at("hub", "worktree").map { it["sha256"] }
  end

  def test_a_conflict_without_a_base_has_no_base
    merge_setup
    id = merge_update(merge_record(kind: "no common base"))
    data = merge_metadata(id)

    assert_equal ["no common base", {"available" => false}], data.values_at("kind", "base")
    refute(only(data["snapshots"]).key?("base"))
    refute(only(data["snapshots"]).key?("candidate"))
  end

  # A replica that changed after the helper read it: the candidate merged other versions.
  def test_the_candidate_of_other_versions_is_not_kept
    merge_setup
    id = merge_update(merge_record(base: "base\n", candidate: "candidate\n", hub: "an older hub\n"))
    snapshot = only(merge_metadata(id)["snapshots"])

    assert_equal({"size" => 5, "sha256" => sha("base\n")}, snapshot["base"])
    refute snapshot.key?("candidate")
    refute_path_exists File.join(@dir, "state", "conflicts", id, "files", sha("candidate\n"))
  end

  # A clean merge is no conflict: its record brings nothing to the entry.
  def test_a_merged_record_brings_no_copy
    merge_setup
    id = merge_update(merge_record(kind: Wt::MergeRun::MERGED, base: "base\n"), kind: "properties changed on both sides")
    data = merge_metadata(id)

    assert_equal({"available" => false}, data["base"])
    refute only(data["snapshots"]).key?("base")
  end

  # Decisions of the user of 2026-12-14 and 2026-12-15: the same versions keep one snapshot; another
  # base or candidate adds one also when the replicas stay as they are; a run without a record of the
  # helper changes neither the snapshots nor whether the entry has a base.
  def test_an_open_entry_gets_a_new_snapshot_only_for_another_base_or_candidate
    merge_setup
    id = merge_update(merge_record(base: "base\n", candidate: "candidate\n"))

    assert_equal id, merge_update(merge_record(base: "base\n", candidate: "candidate\n"))
    assert_equal 1, merge_metadata(id)["snapshots"].size

    assert_equal id, merge_update(nil, kind: "contents changed on both sides")
    data = merge_metadata(id)

    assert_equal [1, {"available" => true}, "contents changed on both sides"], [data["snapshots"].size, data["base"], data["kind"]]

    assert_equal id, merge_update(merge_record(base: "base\n", candidate: "another candidate\n"))
    assert_equal id, merge_update(merge_record(base: "another base\n", candidate: "another candidate\n"))
    assert_equal id, merge_update(merge_record(kind: "no common base"))
    data = merge_metadata(id)
    snapshots = data["snapshots"]

    assert_equal [4, {"available" => false}, "no common base"], [snapshots.size, data["base"], data["kind"]]
    assert_equal [%w[base candidate], %w[base another\ candidate], ["another base", "another candidate"], [nil, nil]],
      snapshots.map { |snapshot| COPIES.map { snapshot.dig(it, "sha256") && kept(id, snapshot.dig(it, "sha256")).chomp } }
    assert_equal [{"available" => true}], [merge_update(merge_record(base: "base\n")).then { merge_metadata(it)["base"] }]
  end
end
