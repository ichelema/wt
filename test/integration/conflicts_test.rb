# frozen_string_literal: true

require "test_helper"
require "digest"
require "json"
require "shellwords"
require "yaml"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# The registry of the conflicts in .git/unison/conflicts and `wt conflicts` (ICH-739; WT_PLAN.md,
# sections 3, 5 and 8), with real Git worktrees and the real Unison.
class ConflictsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  BACKTRACE = /\.rb:\d+:in /
  TIME = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/
  SHA = /\A\h{64}\z/
  EMPTY = Digest::SHA256.hexdigest("")
  MERGE = "merge conflict"
  NO_BASE = "no common base"
  UPDATES = "conflicting updates"
  PROPERTIES = "properties changed on both sides"
  LINKS = "symbolic links changed on both sides"
  USAGE = "Usage: wt conflicts [--all] [--worktree <path>] [--json]"
  NOT_INITIALIZED = "wt: wt is not initialized in this repository: run 'wt init'\n"
  CONFLICT_MESSAGE = "wt: unresolved conflict: the conflicting paths were left as they are\n"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def sync(*args, dir: @tree) = wt("sync", *args, dir:)

  def conflicts(*args, dir: @tree, env: {}) = wt("conflicts", *args, dir:, env:)

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def read(dir, relative) = File.binread(File.join(dir, relative))

  def sha(content) = Digest::SHA256.hexdigest(content)

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def entry(path) = conflict_entries.fetch(conflict_id(path))

  def entry_dir(id) = File.join(conflicts_dir, id)

  def copies(id) = Dir.children(File.join(entry_dir(id), "files")).sort

  def copy(id, sha) = File.binread(File.join(entry_dir(id), "files", sha))

  def metadata(id) = File.join(entry_dir(id), "metadata.json")

  # The command that `wt sync` prints under a conflict with an entry, and its line (ICH-742).
  def manual(path, tree = @tree) = "wt resolve #{Shellwords.escape(path)} --worktree #{Shellwords.escape(tree)} --manual"

  def action(path, tree = @tree) = "  action: #{manual(path, tree)}"

  # Writes +files+ ({ relative => content }) in every directory of +dirs+.
  def write_files(files, *dirs)
    dirs.each { |dir| files.each { |relative, content| write_file(dir, relative, content) } }
  end

  # A first synchronization that registers +tree+ and leaves +files+ on both sides.
  def synchronized(files, tree = @tree)
    write_files(files, @main)
    code, out, err = sync(dir: tree)

    assert_equal [0, ""], [code, err], out
  end

  # A conflict of contents on +path+, which a synchronized +tree+ holds, after a `wt sync` that exits with 10.
  def conflicting(path, tree = @tree, hub: "#{path}, hub\n", worktree: "#{path}, worktree\n")
    write_file(@main, path, hub)
    write_file(tree, path, worktree)
    code, out, = sync(dir: tree)

    assert_equal 10, code, out
    conflict_id(path, tree)
  end

  # The candidate of the merge helper for one line changed on both sides: git merge-file --diff3
  # with the labels of the sides.
  def candidate(hub, base, worktree) = "<<<<<<< hub\n#{hub}||||||| base\n#{base}=======\n#{worktree}>>>>>>> worktree\n"

  # The state that the registry gives to a copy of the merge helper.
  def kept(content) = {"size" => content.bytesize, "sha256" => sha(content)}

  def mode(dir, relative) = format("%04o", File.lstat(File.join(dir, relative)).mode & 0o7777)

  # The state that the registry gives to a regular file.
  def file_state(dir, relative)
    content = read(dir, relative)
    {"type" => "file", "mode" => mode(dir, relative), "size" => content.bytesize, "sha256" => sha(content)}
  end

  # The lines of `wt conflicts` for the open entry +id+ of the pair of +tree+.
  def lines(id, tree = @tree)
    data = conflict_entries.fetch(id)
    ["[CONFLICT] #{tree}: #{data["path"]} (#{data["kind"]})", "  id: #{id}", "  opened: #{data["opened"]}"]
  end

  # T08
  def test_t08_a_conflict_keeps_both_versions_in_a_new_entry
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    write_file(@main, "memory/a.md", "a, hub version\n")
    write_file(@tree, "memory/a.md", "a, worktree version\n")
    hub = file_state(@main, "memory/a.md")
    worktree = file_state(@tree, "memory/a.md")

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err]
    id = conflict_id("memory/a.md")

    assert_match ID, id
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (#{MERGE})", "  id: #{id}", action("memory/a.md"),
      "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    assert_equal ["a, hub version\n", "a, worktree version\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    data = conflict_entries.fetch(id)

    assert_equal({"version" => 1, "id" => id, "pair" => pair_id, "worktree" => @tree, "path" => "memory/a.md",
                  "kind" => MERGE, "status" => "open", "resolved" => nil, "base" => {"available" => true}},
      data.except("opened", "snapshots"))
    assert_match TIME, data["opened"]
    merged = candidate("a, hub version\n", "a\n", "a, worktree version\n")

    assert_equal [{"time" => data["opened"], "reason" => MERGE, "hub" => hub, "worktree" => worktree,
                   "base" => kept("a\n"), "candidate" => kept(merged)}], data["snapshots"]
    assert_equal [hub["sha256"], worktree["sha256"], sha("a\n"), sha(merged)].sort, copies(id)
    assert_equal ["a, hub version\n", "a, worktree version\n", "a\n", merged],
      [copy(id, hub["sha256"]), copy(id, worktree["sha256"]), copy(id, sha("a\n")), copy(id, sha(merged))]
    raw = JSON.parse(File.read(metadata(id)))

    assert_equal [[@tree].pack("m0"), ["memory/a.md"].pack("m0")], raw.values_at("worktree", "path")

    assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts
    assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts(dir: @main)
    code, out, err = conflicts("--json")

    assert_equal [0, ""], [code, err]
    assert_equal({"ok" => true, "code" => 0, "message" => nil, "errors" => [],
                  "conflicts" => [{"id" => id, "pair" => pair_id, "worktree" => @tree, "path" => "memory/a.md",
                                   "kind" => MERGE, "opened" => data["opened"], "missing" => false,
                                   "base" => {"available" => true}, "snapshots" => data["snapshots"]}]},
      JSON.parse(out))

    code, out, = sync("--json")

    assert_equal 10, code
    assert_equal [{"path" => "memory/a.md", "reason" => MERGE, "id" => id, "action" => manual("memory/a.md")}],
      JSON.parse(out)["pairs"].first["conflicts"]
  end

  # T09: delete/modify in both directions and add/add. memory/keep.md stays, or the deletions would
  # empty memory/ and stop on confirmbigdel (E30).
  def test_t09_a_side_that_is_missing_is_recorded_as_missing
    synchronized("memory/keep.md" => "keep\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n")
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, edited in the worktree\n")
    write_file(@main, "memory/b.md", "b, edited in the hub\n")
    File.delete(File.join(@tree, "memory/b.md"))
    write_file(@main, "memory/c.md", "c, hub\n")
    write_file(@tree, "memory/c.md", "c, worktree\n")
    expected = {"memory/a.md" => [UPDATES, {"type" => "missing"}, file_state(@tree, "memory/a.md")],
                "memory/b.md" => [UPDATES, file_state(@main, "memory/b.md"), {"type" => "missing"}],
                "memory/c.md" => [NO_BASE, file_state(@main, "memory/c.md"), file_state(@tree, "memory/c.md")]}

    code, out, = sync

    assert_equal 10, code, out
    expected.each do |path, (reason, hub, worktree)|
      id = conflict_id(path)
      data = conflict_entries.fetch(id)

      assert_equal [reason, {"available" => false}], data.values_at("kind", "base"), path
      assert_equal [hub, worktree], data["snapshots"].first.values_at("hub", "worktree"), path
      assert_equal [hub, worktree].filter_map { it["sha256"] }.sort, copies(id), path
      assert_includes out, "[CONFLICT] #{@tree}: #{path} (#{reason})\n  id: #{id}\n"
    end
    assert_equal ["a, edited in the worktree\n", "b, edited in the hub\n"], [read(@tree, "memory/a.md"), read(@main, "memory/b.md")]
    refute_path_exists File.join(@main, "memory/a.md")
    refute_path_exists File.join(@tree, "memory/b.md")
  end

  # Without another shared path the deletion empties the hub: confirmbigdel stops Unison with 20
  # (E32; decision of the user of 2026-12-13), and that run neither opens nor updates an entry.
  def test_t09_a_deletion_that_empties_a_replica_stops_and_records_nothing
    synchronized("handoff.md" => "next\n")
    id = conflicting("handoff.md")
    before = snapshot(conflicts_dir)
    File.delete(File.join(@main, "handoff.md"))
    write_file(@tree, "handoff.md", "next, edited again\n")

    code, out, = sync

    assert_equal 20, code
    assert_includes out, "confirmbigdel"
    assert_equal "next, edited again\n", read(@tree, "handoff.md")
    assert_equal before, snapshot(conflicts_dir)
    assert_equal [id], conflict_entries.keys
  end

  # An empty file has its size and the SHA-256 of nothing, and an empty copy: it is not a missing file.
  def test_t09_an_empty_file_against_a_deleted_file
    synchronized("memory/keep.md" => "keep\n", "memory/e.md" => "e\n")
    write_file(@main, "memory/e.md", "")
    File.delete(File.join(@tree, "memory/e.md"))

    code, out, = sync

    assert_equal 10, code, out
    data = entry("memory/e.md")

    assert_equal UPDATES, data["kind"]
    assert_equal({"type" => "file", "mode" => mode(@main, "memory/e.md"), "size" => 0, "sha256" => EMPTY},
      data["snapshots"].first["hub"])
    assert_equal({"type" => "missing"}, data["snapshots"].first["worktree"])
    assert_equal [EMPTY], copies(data["id"])
    assert_equal "", copy(data["id"], EMPTY)
  end

  # A directory has the SHA-256 of what is below it and no copy: a change below it is a new snapshot
  # (decision of the user of 2026-12-14).
  def test_t09_a_file_against_a_directory
    synchronized("memory/keep.md" => "keep\n", "memory/k.md" => "k\n")
    write_file(@main, "memory/k.md", "k, hub\n")
    File.delete(File.join(@tree, "memory/k.md"))
    write_file(@tree, "memory/k.md/inside.md", "inside\n")
    hub = file_state(@main, "memory/k.md")

    code, out, = sync

    assert_equal 10, code, out
    assert_includes out, "[CONFLICT] #{@tree}: memory/k.md (#{UPDATES})\n"
    data = entry("memory/k.md")
    worktree = data["snapshots"].first["worktree"]

    assert_equal hub, data["snapshots"].first["hub"]
    assert_equal ["directory", mode(@tree, "memory/k.md")], worktree.values_at("type", "mode")
    assert_match SHA, worktree["sha256"]
    refute worktree.key?("size")
    assert_equal [hub["sha256"]], copies(data["id"])

    write_file(@tree, "memory/k.md/inside.md", "inside, edited\n")

    assert_equal 10, sync.first
    snapshots = entry("memory/k.md")["snapshots"]

    assert_equal 2, snapshots.size
    assert_equal snapshots[0]["hub"], snapshots[1]["hub"]
    refute_equal snapshots[0]["worktree"]["sha256"], snapshots[1]["worktree"]["sha256"]
    assert_equal [hub["sha256"]], copies(data["id"])
  end

  # A symbolic link has the SHA-256 of its target and no copy; the target is not followed.
  def test_a_file_against_a_symbolic_link
    synchronized("memory/keep.md" => "keep\n", "memory/l.md" => "l\n")
    write_file(@main, "memory/l.md", "l, hub\n")
    File.delete(File.join(@tree, "memory/l.md"))
    File.symlink("keep.md", File.join(@tree, "memory/l.md"))

    code, out, = sync

    assert_equal 10, code, out
    data = entry("memory/l.md")

    assert_equal UPDATES, data["kind"]
    assert_equal({"type" => "symlink", "mode" => mode(@tree, "memory/l.md"), "sha256" => sha("keep.md")},
      data["snapshots"].first["worktree"])
    assert_equal [sha("l, hub\n")], copies(data["id"])
  end

  # Points +relative+ of +dir+ to +target+, in place of what was there.
  def link(dir, relative, target)
    full = File.join(dir, relative)
    File.delete(full) if File.symlink?(full)
    File.symlink(target, full)
  end

  def target(dir, relative) = File.readlink(File.join(dir, relative)).b

  # The state that the registry gives to a symbolic link: the SHA-256 of its target, no copy.
  def link_state(dir, relative) = {"type" => "symlink", "mode" => mode(dir, relative), "sha256" => sha(target(dir, relative))}

  # ICH-744: a link with a different target on each side is a conflict (section 14, E46), also in
  # the simulation, also for names and targets that are not ASCII or not UTF-8. The merge helper
  # never runs for a link. The entry closes when the two links are the same again.
  def test_symbolic_links_changed_on_both_sides_are_a_conflict
    names = ["memory/l", "memory/café ñ", "memory/caf\xE9"]
    synchronized("memory/keep.md" => "keep\n")
    names.each { link(@main, it, "base") }

    assert_equal 0, sync.first
    names.each do |name|
      link(@main, name, "hub")
      link(@tree, name, "caf\xE9 worktree")
    end

    code, out, = sync

    assert_equal 10, code, out
    ids = names.to_h { [it, conflict_id(it)] }
    lines = names.map { "[CONFLICT] #{@tree}: #{it} (#{LINKS})\n  id: #{ids[it]}\n".b }
    lines.each { assert_includes out.b, it }
    names.each do |name|
      data = entry(name)

      assert_equal LINKS, data["kind"]
      assert_equal [{"hub" => link_state(@main, name), "worktree" => link_state(@tree, name)}],
        data["snapshots"].map { it.slice("hub", "worktree") }
      assert_equal LINKS, data["snapshots"].first["reason"]
      assert_empty copies(ids[name])
      assert_equal ["hub".b, "caf\xE9 worktree".b], [target(@main, name), target(@tree, name)]
    end
    before = snapshot(conflicts_dir)

    code, out, = sync("--dry-run")

    assert_equal 10, code, out
    lines.each { assert_includes out.b, it }
    code, out, = wt("status", dir: @main)

    assert_equal 10, code, out
    lines.each { assert_includes out.b, it }
    assert_equal before, snapshot(conflicts_dir)

    names.each { link(@tree, it, "hub") }

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync
    names.each { assert_equal "resolved", conflict_entries.fetch(ids[it])["status"] }
    assert_equal [0, "No open conflicts\n", ""], conflicts
  end

  # E46: a link added on both sides with different targets has the same reason as a changed one.
  def test_symbolic_links_added_on_both_sides_are_a_conflict
    synchronized("memory/keep.md" => "keep\n")
    link(@main, "memory/n", "hub")
    link(@tree, "memory/n", "worktree")

    code, out, = sync

    assert_equal 10, code, out
    id = conflict_id("memory/n")

    assert_includes out, "[CONFLICT] #{@tree}: memory/n (#{LINKS})\n  id: #{id}\n"
    assert_equal({"hub" => link_state(@main, "memory/n"), "worktree" => link_state(@tree, "memory/n")},
      entry("memory/n")["snapshots"].first.slice("hub", "worktree"))
  end

  # A reason that is not in the list stays an error, with no entry (section 3): Unison skips a FIFO
  # with "has unknown file type", and wt does not stop it before Unison.
  def test_an_unknown_reason_of_unison_is_an_error_and_no_conflict
    synchronized("memory/a.md" => "a\n")
    File.mkfifo(File.join(@tree, "memory/pipe"))

    code, out, err = sync

    assert_equal [20, "wt: synchronization failed\n"], [code, err], out
    assert_match(%r{^\[ERROR\] #{Regexp.escape(@tree)}: memory/pipe: .*has unknown file type$}, out)
    refute_includes out, "[CONFLICT]"
    assert_equal [0, "No open conflicts\n", ""], conflicts
  end

  # D10: one entry per pair and path while the conflict is open, also for the names that are not
  # ASCII or not UTF-8, which the registry keeps in Base64. A run that changes nothing writes nothing.
  def test_the_same_conflict_keeps_one_entry_and_its_id
    names = ["memory/a.md", "memory/café ñ.md", "memory/caf\xE9.md"]
    synchronized(names.to_h { [it, "base\n"] })
    names.each do |name|
      write_file(@main, name, "hub\n")
      write_file(@tree, name, "worktree\n")
    end

    code, out, = sync

    assert_equal 10, code
    ids = names.to_h { [it, conflict_id(it)] }

    assert_equal ids.values.sort, conflict_entries.keys
    names.each { assert_includes out.b, "[CONFLICT] #{@tree}: #{it} (#{MERGE})\n  id: #{ids[it]}\n".b }
    raw = JSON.parse(File.read(metadata(ids["memory/caf\xE9.md"])))

    assert_equal "memory/caf\xE9.md".b, raw["path"].unpack1("m0")
    before = snapshot(conflicts_dir)

    [sync, sync, wt("sync", "--all", dir: @main)].each do |again, again_out, _|
      assert_equal 10, again
      names.each { assert_includes again_out.b, "[CONFLICT] #{@tree}: #{it} (#{MERGE})\n  id: #{ids[it]}\n".b }
    end
    assert_equal before, snapshot(conflicts_dir)

    code, out, err = conflicts

    assert_equal [0, ""], [code, err]
    names.each { assert_includes out.b, "[CONFLICT] #{@tree}: #{it} (#{MERGE})\n  id: #{ids[it]}\n".b }
    code, out, = conflicts("--json")

    assert_equal 0, code
    assert_equal ["memory/a.md", "memory/café ñ.md", "memory/caf\uFFFD.md"].sort,
      JSON.parse(out)["conflicts"].map { it["path"] }.sort
  end

  # Decision of the user of 2026-12-14: a replica that changed adds a snapshot, and the old copies stay.
  def test_a_replica_that_changed_adds_a_snapshot_and_keeps_the_old_copies
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", worktree: "first version\n")
    write_file(@tree, "memory/a.md", "second version\n")

    code, out, = sync

    assert_equal 10, code
    assert_includes out, "  id: #{id}\n"
    snapshots = conflict_entries.fetch(id)["snapshots"]

    assert_equal 2, snapshots.size
    assert_equal [MERGE, MERGE], snapshots.map { it["reason"] }
    assert_equal snapshots[0]["hub"], snapshots[1]["hub"]
    assert_equal [sha("first version\n"), sha("second version\n")], snapshots.map { it["worktree"]["sha256"] }
    # Every snapshot keeps the base, which stays the same, and the candidate of its versions.
    candidates = ["first version\n", "second version\n"].map { candidate("memory/a.md, hub\n", "a\n", it) }

    assert_equal [[kept("a\n"), kept(candidates[0])], [kept("a\n"), kept(candidates[1])]],
      snapshots.map { it.values_at("base", "candidate") }
    assert_equal [sha("memory/a.md, hub\n"), sha("first version\n"), sha("second version\n"), sha("a\n"),
      *candidates.map { sha(it) }].sort, copies(id)
    assert_equal ["first version\n", "second version\n"], [copy(id, sha("first version\n")), copy(id, sha("second version\n"))]
    assert_equal candidates, candidates.map { copy(id, sha(it)) }
    snapshots.each { assert_match TIME, it["time"] }

    assert_equal 10, sync.first
    assert_equal 2, conflict_entries.fetch(id)["snapshots"].size
  end

  # The worktree takes the content of the hub with other permissions: the same conflict, with a new kind.
  def test_a_change_of_permissions_alone_keeps_the_id_and_updates_the_kind
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))

    code, out, = sync

    assert_equal 10, code, out
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{PROPERTIES})\n  id: #{id}\n"
    data = conflict_entries.fetch(id)

    assert_equal [PROPERTIES, "open"], data.values_at("kind", "status")
    assert_equal [MERGE, PROPERTIES], data["snapshots"].map { it["reason"] }
    assert_equal %w[0600 0640], data["snapshots"].last.values_at("hub", "worktree").map { it["mode"] }
    assert_equal [id], conflict_entries.keys
  end

  # Decision of the user of 2026-12-14: replicas made equal by hand close the entry at the next run
  # of Unison; the entry and its copies stay.
  def test_replicas_made_equal_by_hand_close_the_entry
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    files = copies(id)
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync
    data = conflict_entries.fetch(id)

    assert_equal "resolved", data["status"]
    assert_match TIME, data["resolved"]
    assert_equal 1, data["snapshots"].size
    assert_equal files, copies(id)
    assert_equal [0, "No open conflicts\n", ""], conflicts
    assert_equal [0, "No open conflicts\n", ""], conflicts("--all")
    assert_empty JSON.parse(conflicts("--json")[1])["conflicts"]
    before = snapshot(conflicts_dir)

    assert_equal 0, sync.first
    assert_equal before, snapshot(conflicts_dir), "a resolved entry is not written again"

    write_file(@main, "memory/a.md", "hub, again\n")
    write_file(@tree, "memory/a.md", "worktree, again\n")

    assert_equal 10, sync.first
    refute_equal id, conflict_id("memory/a.md"), "a new conflict on the same path has a new entry"
  end

  # The worktree goes back to the base: Unison brings the version of the hub, and the entry closes.
  def test_a_side_back_to_the_base_closes_the_entry_when_the_other_side_propagates
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    write_file(@tree, "memory/a.md", "a\n")

    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    assert_equal "memory/a.md, hub\n", read(@tree, "memory/a.md")
    assert_equal "resolved", conflict_entries.fetch(id)["status"]
  end

  # For a directory deleted in one replica Unison names the directory alone (section 14): the entry
  # of a file below it stays open, and the directory has its own entry.
  def test_an_entry_below_a_directory_that_unison_names_stays_open
    synchronized("memory/keep.md" => "keep\n", "memory/d/x.md" => "x\n")
    id = conflicting("memory/d/x.md")
    before = File.read(metadata(id))
    FileUtils.rm_rf(File.join(@main, "memory/d"))

    code, out, = sync

    assert_equal 10, code, out
    assert_includes out, "[CONFLICT] #{@tree}: memory/d (#{UPDATES})\n"
    assert_equal before, File.read(metadata(id))
    assert_equal "open", entry("memory/d")["status"]
    assert_equal({"type" => "missing"}, entry("memory/d")["snapshots"].first["hub"])
  end

  # Decision of the user of 2026-12-14: Unison did not look at a path out of the configuration.
  def test_an_entry_of_a_path_removed_from_the_configuration_stays_open
    synchronized("CLAUDE.md" => "rules\n", "handoff.md" => "next\n", "memory/keep.md" => "keep\n")
    id = conflicting("handoff.md")
    File.write(File.join(@state, "config.yml"), YAML.dump("version" => 1, "paths" => %w[CLAUDE.md memory]))
    before = File.read(metadata(id))
    write_file(@main, "memory/new.md", "new\n")

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync
    assert_equal "new\n", read(@tree, "memory/new.md")
    assert_equal before, File.read(metadata(id))
    assert_equal lines(id), conflicts[1].lines(chomp: true)
  end

  # A run that stops before Unison closes nothing: the lock, a check, the recovery of the archives.
  def test_a_synchronization_that_stops_before_unison_closes_nothing
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")
    before = snapshot(conflicts_dir)

    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n")
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      assert_equal 11, sync.first
    end
    assert_equal before, snapshot(conflicts_dir)

    git(@tree, "init", "-q", "memory/tool")

    assert_equal 20, sync.first
    assert_equal before, snapshot(conflicts_dir)
    FileUtils.rm_rf(File.join(@tree, "memory/tool"))

    pair = File.join(@state, "pairs", pair_id)
    Dir.children(pair).grep(/\Aar\h{32}\z/).each { File.delete(File.join(pair, it)) }
    code, out, = sync

    assert_equal 20, code
    assert_includes out, "recovery needed"
    assert_equal before, snapshot(conflicts_dir)
    assert_equal lines(id), conflicts[1].lines(chomp: true)
  end

  # Only the commands that write touch the registry (decision of the user of 2026-12-13): a
  # simulation shows the id of an open entry, and opens or closes nothing.
  def test_a_simulation_and_status_read_the_registry_and_write_nothing
    # Delete/modify conflicts, which the simulation finds too: with auto_merge_text a change of
    # contents on both sides is a merge for the simulation. memory/keep.md keeps memory/ from emptying (E30).
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/keep.md" => "keep\n")
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, worktree\n")
    code, out, = sync

    assert_equal 10, code, out
    id = conflict_id("memory/a.md")
    write_file(@main, "memory/b.md", "b, hub\n")
    File.delete(File.join(@tree, "memory/b.md"))
    before = snapshot(conflicts_dir)

    code, out, = sync("--dry-run")

    assert_equal 10, code
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (#{UPDATES})", "  id: #{id}", action("memory/a.md"),
      "[CONFLICT] #{@tree}: memory/b.md (#{UPDATES})"], out.lines(chomp: true)
    code, out, = wt("status", dir: @main)

    assert_equal 10, code
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{UPDATES})\n  id: #{id}\n#{action("memory/a.md")}\n" \
                         "[CONFLICT] #{@tree}: memory/b.md (#{UPDATES})\n"
    [sync("--dry-run", "--json"), wt("status", "--json", dir: @main)].each do |_, json, _|
      assert_equal [{"path" => "memory/a.md", "reason" => UPDATES, "id" => id, "action" => manual("memory/a.md")},
        {"path" => "memory/b.md", "reason" => UPDATES, "id" => nil, "action" => nil}],
        JSON.parse(json)["pairs"].first["conflicts"]
    end
    assert_equal before, snapshot(conflicts_dir)

    write_files({"memory/a.md" => "equal\n", "memory/b.md" => "equal\n"}, @main, @tree)

    assert_equal 0, sync("--dry-run").first
    code, out, = wt("status", dir: @main)

    # 10 for the last result, which is still a conflict: the simulation finds none.
    assert_equal 10, code
    assert_includes out, "[OK] #{@tree}: nothing to synchronize\n"
    refute_includes out, "[CONFLICT]"
    assert_equal before, snapshot(conflicts_dir)
  end

  # T35: the entries of a pair that was deleted stay (section 8), open, and show that the pair is gone.
  def test_the_entries_of_a_worktree_removed_with_git_stay_and_are_missing
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    pair = pair_id
    git(@main, "worktree", "remove", "--force", @tree)
    missing = ["[MISSING] #{@tree}: memory/a.md (#{MERGE}): pair #{pair} has no usable worktree (removed, prunable, moved or created again)",
      "  id: #{id}", "  opened: #{entry("memory/a.md")["opened"]}"]

    assert_equal [0, "#{missing.join("\n")}\n", ""], conflicts("--worktree", @tree, dir: @main)
    files = copies(id)

    code, out, = wt("sync", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "[DELETED] #{@tree}: pair #{pair} deleted"
    assert_equal [0, "#{missing.join("\n")}\n", ""], conflicts("--all", dir: @main)
    assert_equal [0, "#{missing.join("\n")}\n", ""], conflicts(dir: @main)
    assert_equal [true], JSON.parse(conflicts("--json", dir: @main)[1])["conflicts"].map { it["missing"] }
    assert_equal files, copies(id)
    assert_equal "open", conflict_entries.fetch(id)["status"]
  end

  # `wt remove` synchronizes the pair first: a conflict resolved by hand closes, and the entry stays.
  def test_wt_remove_keeps_the_closed_entry
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")

    code, out, = wt("remove", @tree, dir: @main)

    assert_equal 0, code, out
    refute_path_exists @tree
    versions = ["memory/a.md, hub\n", "memory/a.md, worktree\n", "a\n", candidate("memory/a.md, hub\n", "a\n", "memory/a.md, worktree\n")]

    assert_equal ["resolved", versions.map { sha(it) }.sort], [conflict_entries.fetch(id)["status"], copies(id)]
  end

  # A worktree without a pair has no entries (D14); the union of `wt attach` records its conflicts.
  def test_a_worktree_that_is_not_registered_has_no_entry_until_wt_attach
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@tree, "memory/a.md", "mine\n")

    assert_equal 10, sync.first
    assert_equal 10, wt("sync", "--all", dir: @main).first
    assert_empty Dir.children(conflicts_dir)

    code, out, = wt("attach", dir: @tree)

    assert_equal 10, code
    id = conflict_id("memory/a.md")

    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{NO_BASE})\n  id: #{id}\n"
    assert_equal [pair_id, [sha("hub\n"), sha("mine\n")].sort], [conflict_entries.fetch(id)["pair"], copies(id)]
  end

  # In a linked worktree the entries of its pair; in the hub, or with --all, every entry.
  def test_conflicts_lists_the_pair_of_the_worktree_or_every_pair
    second = tree("second")
    third = tree("third")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    synchronized({}, second)
    first_id = conflicting("memory/a.md")
    second_id = conflicting("memory/b.md", second)
    both = (lines(first_id) + lines(second_id, second)).each_slice(3).sort

    assert_equal [0, "#{lines(first_id).join("\n")}\n", ""], conflicts
    assert_equal [0, "#{lines(second_id, second).join("\n")}\n", ""], conflicts(dir: second)
    assert_equal [0, "No open conflicts\n", ""], conflicts(dir: third)
    hub = conflicts(dir: @main)

    assert_equal [0, ""], hub.values_at(0, 2)
    assert_equal both, hub[1].lines(chomp: true).each_slice(3).sort
    assert_equal hub, conflicts("--all", dir: @main)
    assert_equal hub, conflicts("--all")
    assert_equal [0, "#{lines(second_id, second).join("\n")}\n", ""], conflicts("--worktree", "../second")
    assert_equal [0, "#{lines(first_id).join("\n")}\n", ""], conflicts("--worktree", @tree, dir: @main)
    assert_equal [0, "No open conflicts\n", ""], conflicts("--worktree", third)
    assert_equal [second_id], JSON.parse(conflicts("--json", dir: second)[1])["conflicts"].map { it["id"] }

    assert_equal [20, "", "wt: the main worktree has no pair: #{@main}\n"], conflicts("--worktree", @main)
    unknown = File.join(sandbox, "unknown")

    assert_equal [20, "", "wt: not a linked worktree of #{@main}: #{unknown}\n"], conflicts("--worktree", unknown)
    assert_equal({"ok" => false, "code" => 20, "message" => "not a linked worktree of #{@main}: #{unknown}"},
      JSON.parse(conflicts("--json", "--worktree", unknown)[1]))
  end

  def test_usage_errors
    [%w[--all --worktree x], %w[extra], %w[--quiet], %w[--dry-run], %w[--worktree]].each do |args|
      code, out, err = conflicts(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, "#{USAGE}\n", args.inspect
      refute_match BACKTRACE, err
    end
    assert_equal "wt: --all and --worktree cannot be used together\n", conflicts("--all", "--worktree", @tree)[2].lines.first
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")
    linked = add_worktree(main, File.join(sandbox, "plain-tree"), "--detach")

    assert_equal [20, "", NOT_INITIALIZED], conflicts(dir: main)
    assert_equal [20, "", NOT_INITIALIZED], conflicts("--all", dir: linked)
    assert_equal({"ok" => false, "code" => 20, "message" => NOT_INITIALIZED.delete_prefix("wt: ").chomp},
      JSON.parse(conflicts("--json", dir: main)[1]))
    refute_path_exists File.join(main, ".git", "unison")
  end

  # Decision of the user of 2026-12-14: an entry that wt cannot read is an error of that entry alone,
  # which no command touches; `wt sync` opens a new entry for a conflict that is still open.
  def test_an_entry_that_is_not_valid_is_an_error_and_is_left_as_it_is
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    broken = conflicting("memory/a.md")
    kept = conflicting("memory/b.md")
    kept_lines = lines(kept)
    File.write(metadata(broken), "{not json")
    # The name sorts before any other id: its error comes first.
    empty = File.join(conflicts_dir, "c-00000000")
    Dir.mkdir(empty)
    before = [snapshot(entry_dir(broken)), snapshot(empty)]
    errors = ["#{File.join(empty, "metadata.json")}: No such file or directory @ rb_sysopen - #{File.join(empty, "metadata.json")}; " \
              "wt leaves it as it is", "#{metadata(broken)}: not a valid entry; wt leaves it as it is"]

    code, out, err = conflicts

    assert_equal [20, "wt: #{errors.first}\n"], [code, err]
    assert_equal [*errors.map { "[ERROR] #{it}" }, *kept_lines], out.lines(chomp: true)
    code, out, = conflicts("--json")
    document = JSON.parse(out)

    assert_equal 20, code
    assert_equal [false, 20, errors.first, errors], document.values_at("ok", "code", "message", "errors")
    assert_equal [kept], document["conflicts"].map { it["id"] }

    code, out, = sync

    assert_equal 10, code, out
    renewed = Dir.children(conflicts_dir) - [broken, kept, "c-00000000"]

    assert_equal 1, renewed.size
    renewed = renewed.first
    assert_includes out, "  id: #{renewed}\n"
    assert_includes out, "  id: #{kept}\n"
    assert_equal before, [snapshot(entry_dir(broken)), snapshot(empty)]

    File.write(metadata(kept), JSON.generate(JSON.parse(File.read(metadata(kept))).merge("path" => "not Base64")))
    code, out, = conflicts("--worktree", @tree, dir: @main)

    assert_equal 20, code
    assert_includes out, "[ERROR] #{metadata(kept)}: not a valid entry; wt leaves it as it is\n"
    assert_includes out, "  id: #{renewed}\n"
  end

  # An entry that wt cannot read may be an open conflict: the list never says that none is open
  # (finding #4 of PR #9).
  def test_an_unreadable_entry_is_never_reported_as_no_open_conflicts
    synchronized("memory/a.md" => "a\n")
    broken = conflicting("memory/a.md")
    File.write(metadata(broken), "{not json")

    code, out, = conflicts

    assert_equal [20, ["[ERROR] #{metadata(broken)}: not a valid entry; wt leaves it as it is"]], [code, out.lines(chomp: true)]
  end

  # The cleanup of interrupted writes touches only the entries that wt reads, and a leftover that it
  # cannot remove is no error: an entry that is not valid stays as it is, and never fails the
  # synchronization of a pair (decision of the user of 2026-12-14; finding #2 of PR #9).
  def test_the_cleanup_leaves_the_entries_that_are_not_valid_as_they_are
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    assert_equal 0, sync(dir: other).first
    broken = conflicting("memory/a.md")
    write_file(entry_dir(broken), "files/.tmp-0123456789abcdef", "half")
    write_file(entry_dir(broken), "metadata.json.tmp", "{")
    File.write(metadata(broken), "{not json")
    before = snapshot(entry_dir(broken))

    code, out, = sync(dir: other)

    assert_equal [0, ""], [code, out.lines.grep(/\[ERROR\]/).join]
    assert_equal before, snapshot(entry_dir(broken))
    File.chmod(0o000, File.join(entry_dir(broken), "files"))

    code, out, = sync(dir: other)

    assert_equal [0, ""], [code, out.lines.grep(/\[ERROR\]/).join]
    code, out, = sync("--all", dir: @main)

    assert_equal 10, code, out
    assert_empty out.lines.grep(/\[ERROR\]/)
  ensure
    File.chmod(0o700, File.join(entry_dir(broken), "files")) if broken
  end

  # A valid entry whose leftovers wt cannot remove fails no synchronization: the leftover stays until
  # wt can remove it (finding #1 of the second review of PR #9).
  def test_a_leftover_that_cannot_be_removed_from_a_valid_entry_is_no_error
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    assert_equal 0, sync(dir: other).first
    id = conflicting("memory/a.md")
    files = File.join(entry_dir(id), "files")
    leftover = File.join(files, ".tmp-0123456789abcdef")
    File.write(leftover, "half")

    [0o500, 0o000].each do |mode|
      File.chmod(mode, files)
      code, out, = sync(dir: other)

      assert_equal [0, []], [code, out.lines.grep(/\[ERROR\]/)], "files/ at #{format("%o", mode)}"
      File.chmod(0o700, files)

      assert_path_exists leftover
    end
    code, out, = sync

    assert_equal 10, code, out
    assert_includes out, "  id: #{id}\n"
    refute_path_exists leftover
  ensure
    File.chmod(0o700, files) if files && File.directory?(files)
  end

  def test_a_registry_that_cannot_be_read
    # An open delete/modify, which the simulation finds too, and an open conflict of the merge helper,
    # which the simulation shows as a merge. memory/keep.md keeps memory/ from emptying (E30).
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/keep.md" => "keep\n")
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, worktree\n")

    assert_equal 10, sync.first
    conflicting("memory/b.md")
    File.chmod(0o000, conflicts_dir)

    code, out, err = conflicts

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot read #{Regexp.escape(conflicts_dir)}: Permission denied/, err)
    code, out, = sync("--dry-run")

    assert_equal 10, code, "a simulation shows the conflict without its id"
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (#{UPDATES})", "[PENDING] #{@tree}: merge memory/b.md"], out.lines(chomp: true)
    code, out, = sync

    assert_equal 20, code
    assert_includes out, "[ERROR] #{@tree}: cannot record the conflicts in #{conflicts_dir}: "
  ensure
    File.chmod(0o700, conflicts_dir)
  end

  # A write of the registry that fails is an error of the pair (20), and the entry stays as it was.
  def test_an_entry_that_cannot_be_written_is_an_error_of_the_pair
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    before = File.read(metadata(id))
    File.chmod(0o500, entry_dir(id))
    write_file(@tree, "memory/a.md", "worktree, changed\n")

    code, out, = sync

    assert_equal 20, code
    assert_includes out, "[ERROR] #{@tree}: memory/a.md: cannot record the conflict in #{conflicts_dir}: Permission denied"
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{MERGE})\n  id: #{id}\n#{action("memory/a.md")}\n[PARTIAL]"
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")

    code, out, = sync

    assert_equal 20, code
    assert_includes out, "[ERROR] #{@tree}: memory/a.md: cannot close the conflict #{id} in #{conflicts_dir}: Permission denied"
    assert_equal before, File.read(metadata(id))
  ensure
    File.chmod(0o700, entry_dir(id)) if id
  end

  # A copy that cannot be written is an error of the pair, never a state of the replica: the snapshot
  # would name a copy that is not kept, or call missing a file that exists (finding #1 of PR #9).
  def test_a_copy_that_cannot_be_written_is_an_error_of_the_pair
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    before = File.read(metadata(id))
    files = File.join(entry_dir(id), "files")
    File.chmod(0o500, files)
    write_file(@tree, "memory/a.md", "worktree, changed\n")

    code, out, = sync

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@tree}: memory/a.md: cannot record the conflict in #{conflicts_dir}: Permission denied"
    # The entry is still the one of the conflict: its id stays (finding #2 of the second review of PR #9).
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{MERGE})\n  id: #{id}\n"
    assert_equal before, File.read(metadata(id))
    code, out, = sync("--json")

    assert_equal 20, code
    assert_equal [id], JSON.parse(out)["pairs"].flat_map { it["conflicts"] }.map { it["id"] }
    File.chmod(0o700, files)
    FileUtils.rm_r(files)

    code, out, = sync

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@tree}: memory/a.md: cannot record the conflict in #{conflicts_dir}: No such file or directory"
    assert_equal before, File.read(metadata(id))
  ensure
    File.chmod(0o700, files) if files && File.directory?(files)
  end

  # Like `wt list` it never waits for the lock, and never creates it.
  def test_conflicts_takes_no_lock
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    File.delete(File.join(@state, "sync.lock"))
    before = snapshot(@state)

    assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts
    assert_equal before, snapshot(@state)
    refute_path_exists File.join(@state, "sync.lock")

    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts(dir: @main)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    end
  end

  # The registry holds the shared files: private, like the rest of .git/unison.
  def test_the_entries_are_private
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")

    assert_equal [0o700, 0o700], [entry_dir(id), File.join(entry_dir(id), "files")].map { File.stat(it).mode & 0o777 }
    [metadata(id), *copies(id).map { File.join(entry_dir(id), "files", it) }].each do
      assert_equal 0o600, File.stat(it).mode & 0o777, it
    end
    assert_equal ["files", "metadata.json"], Dir.children(entry_dir(id)).sort
  end

  # A write killed halfway leaves a directory never renamed or a copy never named: `wt conflicts`
  # ignores them, the first run that writes the registry removes them.
  def test_the_leftovers_of_an_interrupted_write_are_removed_by_the_next_synchronization
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    leftover = File.join(conflicts_dir, ".new-0123456789abcdef")
    write_file(leftover, "metadata.json", "{")
    write_file(entry_dir(id), "files/.tmp-0123456789abcdef", "half")
    write_file(entry_dir(id), "metadata.json.tmp", "{")

    assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts
    assert_path_exists leftover

    assert_equal 10, sync.first
    refute_path_exists leftover
    versions = ["memory/a.md, hub\n", "memory/a.md, worktree\n", "a\n", candidate("memory/a.md, hub\n", "a\n", "memory/a.md, worktree\n")]

    assert_equal versions.map { sha(it) }.sort, copies(id)
    refute_path_exists File.join(entry_dir(id), "metadata.json.tmp")
    assert_equal [id], Dir.children(conflicts_dir)
  end

  # Git sets GIT_DIR for a hook, an alias and `git rebase --exec`: the pair stays the one of the
  # current directory.
  def test_inherited_git_variables_do_not_change_the_pair
    other = tree("other")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    synchronized({}, other)
    id = conflicting("memory/a.md")
    conflicting("memory/b.md", other)
    other_git_dir = git(other, "rev-parse", "--absolute-git-dir").chomp
    foreign = File.join(sandbox, "foreign")
    git(sandbox, "init", "-q", "-b", "main", foreign)

    [{"GIT_DIR" => other_git_dir}, {"GIT_DIR" => other_git_dir, "GIT_WORK_TREE" => other},
      {"GIT_DIR" => File.join(foreign, ".git"), "GIT_WORK_TREE" => foreign}].each do |env|
      assert_equal [0, "#{lines(id).join("\n")}\n", ""], conflicts(env:), env.inspect
    end
  end

  # A linked worktree inside another one lists its own pair, and the outer one its own.
  def test_a_nested_worktree_lists_its_own_pair
    outer = tree("outer")
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    synchronized({"memory/a.md" => "a\n"}, outer)
    synchronized({}, inner)
    outer_id = conflicting("memory/a.md", outer, worktree: "outer\n")
    inner_id = conflicting("memory/a.md", inner, worktree: "inner\n")

    assert_equal [0, "#{lines(inner_id, inner).join("\n")}\n", ""], conflicts(dir: inner)
    assert_equal [0, "#{lines(outer_id, outer).join("\n")}\n", ""], conflicts(dir: outer)
    assert_equal [0, "#{lines(inner_id, inner).join("\n")}\n", ""], conflicts(dir: File.join(inner, "memory"))
  end

  def test_a_removed_current_directory_is_one_line_and_20
    code, out, err = wt_in_a_removed_directory(File.join(@tree, "removed"), "conflicts")

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot list the conflicts: No such file or directory.*\n\z/, err)
  end

  def test_help_lists_and_shows_conflicts
    _, out, = wt("help", dir: @main)

    assert_match(/^  conflicts \[--all\] \[--worktree <path>\] \[--json\] +List the open conflicts with their id, worktree and file$/, out)
    code, out, err = wt("help", "conflicts", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "#{USAGE}\n"
    assert_includes out, "--all"
    assert_includes out, "It reads the registry in .git/unison/conflicts and takes no lock."
    assert_equal [0, out, ""], conflicts("--help")
  end
end
