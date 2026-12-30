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

  # `wt conflicts` reads without the lock: an entry that `wt prune` deletes after the list of the names is
  # not there; one that only lost its metadata.json is not valid (ICH-883).
  def test_an_entry_deleted_while_the_registry_is_read_is_not_an_error
    folder = File.join(@dir, "state", "conflicts")
    registry = Wt::ConflictRegistry.new(Repository.new(state_dir: File.join(@dir, "state"), main_worktree: @dir))
    %w[c-00000001 c-00000002].each { FileUtils.mkdir_p(File.join(folder, it)) }
    registry.define_singleton_method(:read_entry) do |name|
      FileUtils.rm_rf(File.join(folder, name)) if name == "c-00000001"
      super(name)
    end

    valid, invalid = registry.entries

    assert_empty valid
    assert_equal ["c-00000002"], invalid.map { File.basename(it.dir) }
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

  # ICH-742: an entry of the merge helper with its copies, for the methods that `wt resolve` uses.
  def resolve_setup
    merge_setup
    @id = merge_update(merge_record(base: "base\n", candidate: "candidate\n"))
    @files = File.join(@dir, "state", "conflicts", @id, "files")
  end

  def entry_path(*parts) = File.join(@dir, "state", "conflicts", @id, *parts)

  # A copy that an agent changed is no copy of its content any more, and keeping the content again
  # copies it again (#keep_bytes and #keep_side).
  def test_kept_names_a_copy_only_while_it_holds_its_content
    resolve_setup
    hub = sha("hub\n")
    worktree = sha("worktree\n")

    assert_equal File.join(@files, hub), @registry.kept(@id, hub)
    assert_nil @registry.kept(@id, sha("never kept\n"))
    assert_nil @registry.kept(@id, "../metadata.json")
    assert_nil @registry.kept(@id, nil)
    [hub, worktree].each { File.write(File.join(@files, it), "changed by an agent\n") }

    assert_nil @registry.kept(@id, hub)
    assert_equal({"size" => 4, "sha256" => hub}, @registry.keep_bytes(@id, "hub\n"))
    assert_equal "hub\n", File.read(@registry.kept(@id, hub))
    assert_equal({"type" => "file", "mode" => format("%04o", File.stat(File.join(@tree, PATH)).mode & 0o7777), "size" => 9,
                  "sha256" => worktree}, @registry.keep_side(@id, @tree, PATH))
    assert_equal "worktree\n", File.read(@registry.kept(@id, worktree))
    assert_empty Dir.children(@files).grep(/\A\.tmp-/)
  end

  # The target of a link, as bytes that need not be UTF-8.
  def test_keep_bytes_keeps_any_bytes_once
    resolve_setup
    target = "caf\xE9 target".b
    before = Dir.children(@files).size

    assert_equal({"size" => target.bytesize, "sha256" => sha(target)}, @registry.keep_bytes(@id, target))
    assert_equal({"size" => target.bytesize, "sha256" => sha(target)}, @registry.keep_bytes(@id, target))
    assert_equal target, File.binread(File.join(@files, sha(target)))
    assert_equal before + 1, Dir.children(@files).size
  end

  def test_write_manual_replaces_the_copies_of_an_earlier_call
    resolve_setup
    folder = entry_path("manual")

    copies = @registry.write_manual(@id, PATH, {"hub" => File.join(@files, sha("hub\n")), "base" => File.join(@files, sha("base\n"))})

    assert_equal({"hub" => File.join(folder, "hub.md"), "base" => File.join(folder, "base.md")}, copies)
    assert_equal ["hub\n", "base\n"], copies.values.map { File.read(it) }
    assert_equal [0o700, 0o600, 0o600], [folder, *copies.values].map { File.stat(it).mode & 0o777 }

    File.write(File.join(folder, "draft.md"), "draft\n")
    copies = @registry.write_manual(@id, PATH, {"worktree" => File.join(@files, sha("worktree\n"))})

    assert_equal({"worktree" => File.join(folder, "worktree.md")}, copies)
    assert_equal %w[draft.md worktree.md], Dir.children(folder).sort
    assert_empty Dir.children(entry_path).grep(/\A\.manual-/)
    assert_equal ["worktree\n", "draft\n"], [copies["worktree"], File.join(folder, "draft.md")].map { File.read(it) }
  end

  # A journal that wt cannot read may hold a resolution written in one replica only: an error, never
  # «no journal». Only an open entry with a journal is interrupted.
  def test_the_journal_of_an_entry
    resolve_setup
    path = entry_path("journal.json")

    assert_nil @registry.journal(@id)
    assert_empty @registry.interrupted
    @registry.write_journal(@id, {"version" => 1, "action" => "apply"})

    assert_equal({"version" => 1, "action" => "apply"}, @registry.journal(@id))
    assert_equal [@id], @registry.interrupted.map(&:id)
    assert_equal 0o600, File.stat(path).mode & 0o777
    File.write(path, "{not json")
    error = assert_raises(Wt::Error) { @registry.journal(@id) }

    assert_equal "#{path} is not a valid journal", error.message
    @registry.remove_journal(@id)

    assert_nil @registry.journal(@id)
    assert_empty @registry.interrupted
    @registry.write_journal(@id, {"version" => 1})
    @registry.update(@merge_pair, conflicts: [], errors: [], paths: ["memory"])

    assert_equal "resolved", merge_metadata(@id)["status"]
    assert_empty @registry.interrupted
    assert_empty Wt::ConflictRegistry.new(Repository.new(state_dir: File.join(@dir, "none"), main_worktree: @hub)).interrupted
  end

  # The snapshot that --manual showed is an index of the snapshots; any other value makes the entry
  # one that wt cannot read.
  def test_analyzed_names_a_snapshot
    resolve_setup
    entry = @registry.entry(@id)

    assert_nil entry.analyzed
    @registry.mark_analyzed(entry)

    assert_equal 0, @registry.entry(@id).analyzed
    File.write(File.join(@tree, PATH), "worktree, changed\n")
    @registry.refresh(@registry.entry(@id), @merge_pair)
    data = merge_metadata(@id)

    assert_equal [2, 0], [data["snapshots"].size, data["analyzed"]]
    assert_equal [nil, nil], data["snapshots"].last.values_at("base", "candidate")
    assert_equal sha("worktree, changed\n"), data["snapshots"].last.dig("worktree", "sha256")
    [2, -1, "1", 1.0].each do |value|
      File.write(entry_path("metadata.json"), JSON.generate(data.merge("analyzed" => value)))

      assert_kind_of Wt::ConflictRegistry::Invalid, @registry.entry(@id), value.inspect
    end
    File.write(entry_path("metadata.json"), JSON.generate(data.merge("analyzed" => 1)))

    assert_equal 1, @registry.entry(@id).analyzed
  end

  # Two states are the same version when type, permissions and content are; the size is not compared.
  def test_same_compares_type_mode_and_content
    resolve_setup
    hub = @registry.state(@hub, PATH)

    assert Wt::ConflictRegistry.same?(hub, hub.except("size"))
    refute Wt::ConflictRegistry.same?(hub, hub.merge("mode" => "0001"))
    refute Wt::ConflictRegistry.same?(hub, @registry.state(@tree, PATH))
    assert Wt::ConflictRegistry.same?({"type" => "missing"}, @registry.state(@hub, "memory/none.md"))
  end
end
