# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# The deletion of the state of the pairs that ended (ICH-729; WT_PLAN.md, sections 6, 7 and 8): the
# orphans, whose worktree Git no longer lists, the generations retired by a new registration and the
# directories of pairs/ that no entry names. Real Git worktrees and the real Unison.
class StalePairsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  ARCHIVE = /\Aar\h{32}\z/
  UNNAMED = "0123456789abcdef"
  ORPHAN = "its worktree is no longer listed by Git"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
    @processes = []
  end

  def teardown
    @processes.each do |process|
      Process.kill("KILL", process.pid)
    rescue Errno::ESRCH
      # already gone
    ensure
      process.join
    end
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  # Linked worktrees outside the hub, in the order of +names+. Git lists them in the order of their
  # names: the tests that read the lines of `wt sync --all` give the names in that order.
  def trees(*names) = names.map { add_worktree(@main, File.join(sandbox, it), "--detach") }

  def marker(tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree) = File.read(marker(tree)).chomp

  def pairs_dir = File.join(@state, "pairs")

  def pair_dirs = Dir.children(pairs_dir).sort

  def registry_path = File.join(@state, "state", "pairs.json")

  def results_path = File.join(@state, "state", "results.json")

  def registry = File.exist?(registry_path) ? JSON.parse(File.read(registry_path))["pairs"] : []

  def registered_ids = registry.map { it["id"] }

  def results = JSON.parse(File.read(results_path))["pairs"]

  # Every entry under .git/unison: a simulation creates and removes tmp/, which changes only the
  # time of .git/unison itself (decision of the user of 2026-12-13).
  def state = snapshot(@state).except(".")

  # The hub holds memory/a.md and `wt sync --all` registers every linked worktree.
  def synchronized
    write_file(@main, "memory/a.md", "a\n")
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
  end

  # Removes +tree+ with Git alone, as a user or an agent does without wt, and returns the id of its pair.
  def remove_with_git(tree)
    id = pair_id(tree)
    git(@main, "worktree", "remove", "--force", tree)
    id
  end

  def deleted_line(tree, id, reason = ORPHAN) = "[DELETED] #{tree}: pair #{id} deleted (#{reason})"

  def kept_path(id, relative) = File.join(@state, "state", "kept", id, relative)

  def kept_line(tree, path, id)
    "[KEPT] #{tree}: #{path}: deleted in the hub by the last run of its pair; copy in #{kept_path(id, path)}"
  end

  # Propagates the deletions of +paths+ in +tree+ to the hub with `wt sync --all`.
  def propagate_deletions(tree, *paths)
    paths.each { File.delete(File.join(tree, it)) }
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
  end

  def missing_line(tree, id, last, deletes: true)
    "[MISSING] #{tree}: pair #{id} has no usable worktree (removed, prunable, moved or created again); #{last}" \
      "#{"; the next wt sync deletes it" if deletes}"
  end

  # T35, second part: `git worktree remove` with an open conflict, then the commands of wt.
  def test_t35_a_worktree_removed_with_git_is_shown_until_the_next_sync_deletes_its_pair
    kept, gone = trees("kept", "gone")
    synchronized
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(gone, "memory/a.md", "a, gone\n")

    assert_equal 10, wt("sync", dir: gone).first
    write_file(@main, "memory/a.md", "a\n")
    conflicts = snapshot(conflicts_dir)
    id = remove_with_git(gone)
    time = results.fetch(id)["time"]
    before = state

    first = wt("status", dir: @main)

    assert_equal [0, ""], first.values_at(0, 2), first[1]
    assert_equal ["[LAST] #{kept}: #{results.fetch(pair_id(kept))["time"]} ok", "[OK] #{kept}: nothing to synchronize",
      missing_line(gone, id, "last result #{time} conflict"),
      "[LAST CONFLICT] #{gone}: memory/a.md (merge conflict)"], first[1].lines(chomp: true)
    assert_equal before, state
    assert_equal first, wt("status", dir: @main)
    assert_equal before, state

    code, out, err = wt("sync", "--dry-run", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal ["[OK] #{kept}: nothing to synchronize",
      "[MISSING] #{gone}: pair #{id} has no worktree that Git lists; the next wt sync deletes it"], out.lines(chomp: true)
    assert_equal before, state

    assert_equal [0, "#{deleted_line(gone, id)}\n[OK] #{kept}: synchronization complete\n", ""], wt("sync", dir: kept)
    refute_path_exists File.join(pairs_dir, id)
    assert_equal [[pair_id(kept)], [pair_id(kept)], [pair_id(kept)]], [registered_ids, pair_dirs, results.keys]
    # The entry of the conflict stays with its copies (section 8), open, and shows that its pair is gone.
    assert_equal conflicts, snapshot(conflicts_dir)
    entry = conflict_id("memory/a.md")

    assert_equal [id, gone, "open"], conflict_entries.fetch(entry).values_at("pair", "worktree", "status")
    code, out, err = wt("conflicts", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal ["[MISSING] #{gone}: memory/a.md (merge conflict): pair #{id} has no usable worktree " \
                  "(removed, prunable, moved or created again)", "  id: #{entry}"], out.lines(chomp: true).first(2)

    code, out, err = wt("status", dir: @main)

    assert_equal [0, ""], [code, err]
    refute_includes out, gone
    refute_includes out, "[MISSING]"
  end

  # Only the commands that write delete an orphan (decision of the user of 2026-12-13).
  def test_status_and_the_simulation_do_not_delete_an_orphan
    kept, gone = trees("kept", "gone")
    synchronized
    id = remove_with_git(gone)
    before = state

    # --worktree limits the report to one pair: the one of the orphan, or another one.
    [[%w[status], true], [["status", "--worktree", gone], true], [%w[sync --dry-run], true],
      [["status", "--worktree", kept], false]].each do |command, shown|
      code, out, err = wt(*command, dir: @main)

      assert_equal [0, ""], [code, err], command.inspect
      assert_equal shown, out.include?("[MISSING] #{gone}: pair #{id} has no"), "#{command.inspect}: #{out}"
      refute_includes out, "[DELETED]", command.inspect
      assert_equal before, state, command.inspect
    end
    assert_includes registered_ids, id
  end

  # `wt sync`, `wt sync --all`, `wt attach` and `wt remove` delete an orphan, also when they run
  # another pair.
  def test_every_command_that_writes_deletes_an_orphan
    kept = trees("kept").first
    synchronized
    commands = {
      "sync" => -> { wt("sync", dir: kept) },
      "sync --all" => -> { wt("sync", "--all", dir: @main) },
      "attach" => -> { wt("attach", kept, dir: @main) },
      "remove" => -> { wt("remove", add_worktree(@main, File.join(sandbox, "victim"), "--detach"), dir: @main) }
    }
    commands.each_with_index do |(name, command), index|
      gone = add_worktree(@main, File.join(sandbox, "gone#{index}"), "--detach")

      assert_equal 0, wt("attach", gone, dir: @main).first, name
      id = remove_with_git(gone)

      code, out, err = command.call

      assert_equal [0, ""], [code, err], "#{name}: #{out}"
      assert_equal deleted_line(gone, id), out.lines(chomp: true).first, name
      refute_includes registered_ids, id, name
      refute_path_exists File.join(pairs_dir, id), name
      refute_includes results.keys, id, name
    end
    assert_equal [[pair_id(kept)], [pair_id(kept)]], [registered_ids, pair_dirs]
  end

  def test_json_and_quiet_report_the_deletion_without_changing_the_exit_code
    kept, first, second = trees("kept", "first", "second")
    synchronized
    id = remove_with_git(first)

    code, out, err = wt("sync", "--json", dir: kept)
    document = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal [true, 0, nil], document.values_at("ok", "code", "message")
    assert_equal [{"worktree" => first, "id" => id, "reason" => "orphan", "error" => nil, "kept" => []}], document["deleted"]
    assert_equal [], document["orphans"]
    assert_equal [[kept, "ok"]], document["pairs"].map { it.values_at("worktree", "outcome") }

    id = remove_with_git(second)

    assert_equal [0, "", ""], wt("sync", "--quiet", dir: kept)
    refute_includes registered_ids, id
    refute_path_exists File.join(pairs_dir, id)
  end

  # The simulation lists the orphans in its JSON document, and deletes none.
  def test_json_of_the_simulation_lists_the_orphans
    kept, gone = trees("kept", "gone")
    synchronized
    id = remove_with_git(gone)

    code, out, err = wt("sync", "--dry-run", "--json", dir: @main)
    document = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal [[], [{"worktree" => gone, "id" => id}]], document.values_at("deleted", "orphans")
    assert_equal [kept], document["pairs"].map { it["worktree"] }
    assert_includes registered_ids, id
  end

  # Several orphans at once; the pair that stays keeps its archives, its backups and its fingerprint.
  def test_several_orphans_are_deleted_and_an_active_pair_stays_as_it_is
    kept, runner, *gone = trees("kept", "runner", "gone1", "gone2", "gone3")
    synchronized
    write_file(kept, "memory/b.md", "b\n")

    assert_equal 0, wt("sync", dir: kept).first
    write_file(kept, "memory/b.md", "b, changed\n")

    assert_equal 0, wt("sync", dir: kept).first
    kept_id = pair_id(kept)
    kept_dir = File.join(pairs_dir, kept_id)

    refute_empty Dir.children(kept_dir).grep(ARCHIVE)
    refute_empty Dir.children(File.join(kept_dir, "backup")), "Unison kept a backup of memory/b.md"
    files = snapshot(kept_dir)
    entry = registry.find { it["id"] == kept_id }
    ids = gone.map { remove_with_git(it) }

    code, out, err = wt("sync", dir: runner)

    assert_equal [0, ""], [code, err]
    assert_equal [*gone.zip(ids).map { deleted_line(*it) }, "[OK] #{runner}: synchronization complete"],
      out.lines(chomp: true)
    assert_equal [kept_id, pair_id(runner)].sort, pair_dirs
    assert_equal files, snapshot(kept_dir)
    assert_equal entry, registry.find { it["id"] == kept_id }
    assert_equal [kept_id, pair_id(runner)].sort, results.keys.sort
  end

  # Git still lists a prunable worktree, a locked one whose directory is gone and one moved by hand
  # (section 14, E17): their pairs are not orphans until `git worktree prune`.
  def test_a_worktree_that_git_still_lists_is_not_an_orphan
    kept, locked, moved, pruned = trees("kept", "locked", "moved", "pruned")
    synchronized
    ids = [locked, moved, pruned].map { pair_id(it) }
    git(@main, "worktree", "lock", locked)
    FileUtils.rm_rf(locked)
    File.rename(moved, File.join(sandbox, "moved by hand"))
    FileUtils.rm_rf(pruned)
    listed = git(@main, "worktree", "list", "--porcelain")

    [locked, moved, pruned].each { assert_includes listed, "worktree #{it}\n" }

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    refute_includes out, "[DELETED]"
    assert_equal [pair_id(kept), *ids].sort, pair_dirs
    assert_equal [pair_id(kept), *ids].sort, registered_ids.sort

    code, out, = wt("status", dir: @main)

    assert_equal 0, code
    expected = [locked, moved, pruned].zip(ids).map do |tree, id|
      missing_line(tree, id, "last result #{results.fetch(id)["time"]} ok", deletes: false)
    end

    assert_equal expected, out.lines(chomp: true).grep(/\A\[MISSING\]/)

    git(@main, "worktree", "prune")
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_equal [deleted_line(moved, ids[1]), deleted_line(pruned, ids[2])], out.lines(chomp: true).first(2)
    assert_equal [pair_id(kept), ids[0]].sort, pair_dirs
    assert_equal [pair_id(kept), ids[0]].sort, registered_ids.sort
  end

  # The directory above a worktree moved, with a symbolic link left at its old place: Git still lists
  # the path of the registry and the worktree works through the link, while its real path is new.
  # The path as Git prints it decides: the pair is not an orphan. Unison would find no archive for
  # the new real path (E51): the worktree stays in recovery until `wt attach` (ICH-732).
  def test_a_worktree_that_git_lists_through_a_link_stays_in_recovery
    FileUtils.mkdir_p(File.join(sandbox, "parent"))
    tree = add_worktree(@main, File.join(sandbox, "parent", "tree"), "--detach")
    synchronized
    id = pair_id(tree)
    File.rename(File.join(sandbox, "parent"), File.join(sandbox, "moved parent"))
    File.symlink(File.join(sandbox, "moved parent"), File.join(sandbox, "parent"))
    real = File.join(sandbox, "moved parent", "tree")

    assert_includes git(@main, "worktree", "list", "--porcelain"), "worktree #{tree}\n"

    code, out, = wt("status", dir: @main)

    assert_equal 20, code, out
    refute_includes out, "the next wt sync deletes it"
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes out, moved_line(id, tree, real)
    refute_includes out, deleted_line(tree, id)
    assert_includes pair_dirs, id
  end

  # The same link, then `wt attach` and the directory behind it disappears (a disk that is not
  # mounted): Git lists the path of the link as prunable, the registry holds the real path of the new
  # generation. The marker of the worktree still names that pair: it is not an orphan, and it is
  # there when the directory comes back (finding #4 of the review of PR #7).
  def test_a_prunable_worktree_behind_a_changed_link_keeps_its_pair
    disk = File.join(sandbox, "disk1")
    FileUtils.mkdir_p(disk)
    tree = add_worktree(@main, File.join(disk, "tree"), "--detach")
    synchronized
    File.rename(disk, File.join(sandbox, "disk2"))
    File.symlink(File.join(sandbox, "disk2"), disk)

    assert_equal 0, wt("attach", tree, dir: @main).first
    id = pair_id(tree)
    File.rename(File.join(sandbox, "disk2"), File.join(sandbox, "unmounted"))

    assert_includes git(@main, "worktree", "list", "--porcelain"), "worktree #{tree}\nHEAD"
    code, out, = wt("status", dir: @main)

    assert_equal 0, code, out
    refute_includes out, "the next wt sync deletes it"
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 0, code, out
    refute_includes out, "pair #{id} deleted"
    assert_includes pair_dirs, id

    File.rename(File.join(sandbox, "unmounted"), File.join(sandbox, "disk2"))

    assert_equal 0, wt("sync", "--all", dir: @main).first
    assert_equal id, pair_id(tree)
  end

  # The error line of a worktree at +moved+ whose marker names pair +id+, registered at +old+.
  def moved_line(id, old, moved) = "[ERROR] #{moved}: pair #{id} (#{old}): its worktree moved to #{moved} since the last synchronization"

  # `git worktree move`: the marker of the worktree at the new path names the pair of the old path.
  # That pair is no orphan, and the worktree is no new one for D14: it stays in recovery, with its
  # files as they are, until `wt attach` (ICH-732; decisions of the user of 2026-12-19).
  def test_a_worktree_moved_by_git_keeps_the_pair_of_its_old_path
    tree = trees("tree").first
    synchronized
    old = pair_id(tree)
    moved = File.join(sandbox, "moved")
    git(@main, "worktree", "move", tree, moved)
    files = snapshot(File.join(moved, "memory"))

    code, out, = wt("status", dir: @main)

    assert_equal 20, code, out
    assert_includes out, "[MISSING] #{tree}: pair #{old} has no usable worktree (removed, prunable, moved or created again); "
    refute_includes out, "the next wt sync deletes it"
    2.times do
      code, out, = wt("sync", "--all", dir: @main)

      assert_equal 20, code, out
      assert_includes out, moved_line(old, tree, moved)
      refute_includes out, "[DELETED]"
      assert_equal [[old], [old]], [registered_ids, pair_dirs]
    end
    assert_equal files, snapshot(File.join(moved, "memory"))
  end

  # ICH-732: a new worktree on the old path of a moved one gets a new generation (D14), which takes
  # the entry of the old path; the directory of the old pair stays, since the marker of the moved
  # worktree names it. That worktree stays in recovery until `wt attach` deletes it.
  def test_a_new_worktree_on_the_old_path_keeps_the_pair_of_the_moved_one
    tree = trees("tree").first
    synchronized
    old = pair_id(tree)
    write_file(tree, "memory/a.md", "a, not synchronized\n")
    moved = File.join(sandbox, "moved")
    git(@main, "worktree", "move", tree, moved)
    add_worktree(@main, tree, "--detach")

    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    new = pair_id(tree)

    assert_includes out, "[REGISTERED] #{tree}: new pair #{new}\n"
    # wt sync --all checks every worktree before it registers any.
    assert_includes out, moved_line(old, tree, moved)
    refute_includes out, "[DELETED]"
    assert_equal [[new], [new, old].sort], [registered_ids, pair_dirs]
    assert_equal "a, not synchronized\n", File.read(File.join(moved, "memory/a.md"))
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{moved}: the marker of the worktree names pair #{old}, which the registry does not hold"
    assert_equal [new, old].sort, pair_dirs

    code, out, = wt("attach", moved, dir: @main)

    assert_equal 10, code, out
    assert_equal deleted_line(moved, old, "replaced by a new registration"), out.lines(chomp: true).first
    refute_includes pair_dirs, old
  end

  # ICH-732: a marker copied from another worktree names a pair that is not the one of its path.
  # `wt attach` gives the worktree a new generation, but never deletes the pair that the marker of
  # the other worktree still names (WT_PLAN.md, section 8, «Rimozione» point 5).
  def test_attach_never_deletes_the_pair_of_another_worktree
    first, second = trees("first", "second")
    synchronized
    ids = [first, second].map { pair_id(it) }
    File.write(marker(second), "#{ids[0]}\n")

    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes out, moved_line(ids[0], first, second)
    code, out, = wt("attach", second, dir: @main)

    assert_equal 0, code, out
    assert_equal deleted_line(second, ids[1], "replaced by a new registration"), out.lines(chomp: true).first
    refute_includes out, "pair #{ids[0]} deleted"
    assert_equal [0, "[OK] #{first}: synchronization complete\n", ""], wt("sync", dir: first)
    assert_equal [ids[0], pair_id(second)].sort, pair_dirs
  end

  # The hostile environment of CLAUDE.md: a worktree nested in a moved one. Git lists the inner one at
  # its old path, as prunable; the outer one stays in recovery, and neither pair is deleted.
  def test_a_worktree_nested_in_a_moved_one_keeps_both_pairs
    outer = trees("outer").first
    inner = add_worktree(@main, File.join(outer, "inner"), "--detach")
    synchronized
    ids = [outer, inner].map { pair_id(it) }
    moved = File.join(sandbox, "moved")
    git(@main, "worktree", "move", outer, moved)

    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes out, moved_line(ids[0], outer, moved)
    refute_includes out, "[DELETED]"
    assert_equal ids.sort, pair_dirs
  end

  # A directory that no entry names is deleted only under the name of an id.
  def test_a_directory_that_no_pair_names_is_deleted_only_under_the_name_of_an_id
    tree = trees("tree").first
    synchronized
    write_file(pairs_dir, "#{UNNAMED}/arold", "left behind\n")
    others = ["keep-me", "caf\xE9".b, "#{UNNAMED}0"].map { FileUtils.mkdir_p(File.join(pairs_dir.b, it)).first }
    write_file(pairs_dir, "fedcba9876543210", "a file, not a directory\n")

    code, out, err = wt("sync", dir: tree)

    assert_equal [0, ""], [code, err]
    assert_equal ["[DELETED] pairs/#{UNNAMED}: state directory that no pair names deleted",
      "[OK] #{tree}: synchronization complete"], out.lines(chomp: true)
    refute_path_exists File.join(pairs_dir, UNNAMED)
    others.each { assert File.directory?(it), it }
    assert_path_exists File.join(pairs_dir, "fedcba9876543210")
    assert_equal [pair_id(tree)], registered_ids

    assert_equal [0, "[OK] #{tree}: synchronization complete\n", ""], wt("sync", dir: tree)
  end

  # A repository without linked worktrees has no marker, and a worktree that was never registered
  # has none either: neither keeps a directory without an entry.
  def test_a_directory_without_an_entry_is_deleted_without_markers
    write_file(pairs_dir, "#{UNNAMED}/arold", "left behind\n")

    assert_equal [0, "[DELETED] pairs/#{UNNAMED}: state directory that no pair names deleted\n" \
                     "All replicas hold the same files after 1 pass\n", ""], wt("sync", "--all", dir: @main)
    refute_path_exists File.join(pairs_dir, UNNAMED)

    tree = trees("tree").first
    write_file(tree, "memory/own.md", "own\n")
    write_file(pairs_dir, "#{UNNAMED}/arold", "left behind\n")
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 10, code, out
    assert_equal "[DELETED] pairs/#{UNNAMED}: state directory that no pair names deleted", out.lines(chomp: true).first
    refute_path_exists File.join(pairs_dir, UNNAMED)
    refute_path_exists marker(tree)
  end

  def test_json_reports_a_deleted_directory_without_a_worktree
    tree = trees("tree").first
    synchronized
    FileUtils.mkdir_p(File.join(pairs_dir, UNNAMED))

    code, out, = wt("sync", "--json", dir: tree)

    assert_equal 0, code
    assert_equal [{"worktree" => nil, "id" => UNNAMED, "reason" => "unnamed", "error" => nil, "kept" => []}],
      JSON.parse(out)["deleted"]
  end

  # Without the registry every directory would have no entry: the markers name them (decision of
  # the user of 2026-12-14). A worktree with a marker had a base, so D14 registers none of them: every
  # one stays in recovery until `wt attach`, also when the directory that its marker names is gone
  # too (ICH-732; decision of the user of 2026-12-19). A deletion not yet synchronized stays deleted.
  def test_a_lost_registry_keeps_every_worktree_with_a_marker_in_recovery
    first, second = trees("first", "second")
    synchronized
    ids = [first, second].map { pair_id(it) }
    File.delete(File.join(first, "memory/a.md"))
    File.delete(registry_path)
    FileUtils.rm_r(File.join(pairs_dir, ids[1]))

    2.times do
      code, out, err = wt("sync", "--all", dir: @main)

      assert_equal [20, "wt: synchronization failed\n"], [code, err]
      [first, second].zip(ids).each do |tree, id|
        assert_includes out, "[ERROR] #{tree}: the marker of the worktree names pair #{id}, which the registry does not hold; " \
                             "recovery needed, nothing was synchronized; 'wt attach #{tree}' starts a new base"
      end
      refute_includes out, "[DELETED]"
      assert_equal [[], [ids[0]]], [registered_ids, pair_dirs]
      refute_path_exists File.join(first, "memory/a.md")
    end
    assert_equal 20, wt("status", dir: @main).first

    code, out, = wt("attach", first, dir: @main)

    assert_equal 0, code, out
    assert_equal deleted_line(first, ids[0], "replaced by a new registration"), out.lines(chomp: true).first
    assert_equal [[pair_id(first)], [pair_id(first)]], [registered_ids, pair_dirs]
    assert_equal "a\n", File.read(File.join(first, "memory/a.md")), "the union of wt attach brings it back"
  end

  # A marker that wt cannot read may name any directory: none is deleted, and the error is of the
  # pair of that marker alone.
  def test_an_unreadable_marker_keeps_the_directories_without_an_entry
    first, second = trees("first", "second")
    synchronized
    FileUtils.mkdir_p(File.join(pairs_dir, UNNAMED))
    unreadable = marker(first)
    File.chmod(0o000, unreadable)

    code, out, err = wt("sync", "--all", dir: @main)
    File.chmod(0o600, unreadable)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    lines = out.lines(chomp: true)

    assert_match(/\A\[ERROR\] #{Regexp.escape(first)}: cannot read the marker of #{Regexp.escape(first)}: .*Permission denied/,
      lines.first)
    assert_equal ["[OK] #{second}: synchronization complete"], lines.drop(1)
    assert File.directory?(File.join(pairs_dir, UNNAMED))

    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 0, code
    assert_equal "[DELETED] pairs/#{UNNAMED}: state directory that no pair names deleted", out.lines(chomp: true).first
  ensure
    File.chmod(0o600, unreadable) if unreadable && File.exist?(unreadable)
  end

  # A directory that cannot be deleted is an error, with exit code 20, and keeps its entry; the
  # other pairs run. The next command deletes it.
  def test_a_pair_that_cannot_be_deleted_keeps_its_entry_and_is_an_error
    [".", "backup"].each do |locked|
      kept, gone = trees("kept#{locked.size}", "gone#{locked.size}")
      synchronized
      write_file(@main, "memory/a.md", "a, #{locked}\n")
      id = remove_with_git(gone)
      dir = File.join(pairs_dir, id)
      write_file(dir, File.join(locked, "inside"), "inside\n")
      File.chmod(0o555, File.join(dir, locked))

      code, out, err = wt("sync", "--all", dir: @main)

      File.chmod(0o700, File.join(dir, locked))
      message = "cannot delete #{dir}: Permission denied"

      assert_equal 20, code, locked
      assert_match(/\Awt: #{Regexp.escape(message)}.*\n\z/, err, locked)
      assert_match(/\A\[ERROR\] #{Regexp.escape(gone)}: #{Regexp.escape(message)}.*\n/, out, locked)
      assert_includes out, "\n[OK] #{kept}: synchronization complete\n", locked
      assert_includes registered_ids, id, locked
      assert File.directory?(dir), locked
      assert_equal "a, #{locked}\n", File.read(File.join(kept, "memory/a.md")), locked

      code, out, err = wt("sync", "--all", dir: @main)

      assert_equal [0, ""], [code, err], locked
      assert_equal deleted_line(gone, id), out.lines(chomp: true).first, locked
      refute_includes registered_ids, id, locked
      refute_path_exists dir, locked
    end
  end

  # A deletion done before an error stays in the report: no later command would show it.
  def test_a_deletion_before_a_refusal_stays_in_the_report
    tracked = add_worktree(@main, File.join(sandbox, "tracked"), "-b", "tracked")
    gone = trees("gone").first
    synchronized
    id = remove_with_git(gone)
    write_file(tracked, "memory/x.md", "x\n")
    git(tracked, "add", "-f", "--", "memory/x.md")
    git(tracked, "commit", "-q", "-m", "track a shared path")

    code, out, err = wt("sync", dir: tracked)

    assert_equal [20, "#{deleted_line(gone, id)}\n"], [code, out]
    assert_equal ["wt: invalid paths in the allowlist:", "  memory: contains files tracked by Git in #{tracked}"],
      err.lines(chomp: true)
    refute_includes registered_ids, id

    add_worktree(@main, gone, "--detach")

    assert_equal 0, wt("attach", gone, dir: @main).first
    id = remove_with_git(gone)
    code, out, = wt("sync", "--json", dir: tracked)
    document = JSON.parse(out)

    assert_equal [20, 20, false], [code, *document.values_at("code", "ok")]
    assert_equal [{"worktree" => gone, "id" => id, "reason" => "orphan", "error" => nil, "kept" => []}], document["deleted"]
  end

  # pairs/ that wt may enter but not list: the orphan is deleted, then the directories without an
  # entry cannot be read. The deletion stays in the report.
  def test_a_deletion_before_an_unreadable_pairs_directory_stays_in_the_report
    gone = trees("gone").first
    synchronized
    id = remove_with_git(gone)
    File.chmod(0o300, pairs_dir)

    code, out, err = wt("sync", dir: @main)

    File.chmod(0o700, pairs_dir)

    assert_equal 20, code
    assert_match(/\Awt: cannot read #{Regexp.escape(pairs_dir)}: Permission denied/, err)
    refute_path_exists File.join(pairs_dir, id)
    assert_equal "#{deleted_line(gone, id)}\n", out
  ensure
    File.chmod(0o700, pairs_dir)
  end

  # A state without pairs/: the orphan has no directory left to delete, and no directory is without an entry.
  def test_a_missing_pairs_directory_deletes_the_entry_of_an_orphan
    gone = trees("gone").first
    synchronized
    id = remove_with_git(gone)
    FileUtils.rm_rf(pairs_dir)

    assert_equal [0, "#{deleted_line(gone, id)}\nAll replicas hold the same files after 1 pass\n", ""],
      wt("sync", dir: @main)
    assert_empty registry
  end

  # An id of a damaged registry such as ".." would lead out of pairs/: nothing is deleted.
  def test_an_orphan_entry_whose_id_is_not_an_id_deletes_nothing
    gone = File.join(sandbox, "gone")
    File.write(registry_path, JSON.generate("version" => 1, "pairs" => [{"id" => "..", "worktree" => [gone].pack("m0"), "archives" => nil}]))
    # The first synchronization saves the hub (ICH-809), then nothing changes any more.
    assert_equal 20, wt("sync", dir: @main).first
    before = snapshot(@state)
    files = snapshot

    code, out, err = wt("sync", "--dry-run", dir: @main)

    assert_equal [0, "[MISSING] #{gone}: pair .. has no worktree that Git lists; the next wt sync deletes it\n", ""],
      [code, out, err]

    code, out, err = wt("sync", dir: @main)
    message = "#{pairs_dir}/..: not the id of a pair; wt leaves it as it is"

    assert_equal [20, "wt: #{message}\n"], [code, err]
    assert_equal "[ERROR] #{gone}: #{message}", out.lines(chomp: true).first
    assert_equal before, snapshot(@state)
    assert_equal files, snapshot
    assert_equal [".."], registered_ids
  end

  # Ctrl-C after the directory and before the registry: an entry without a directory, for a pair that
  # is not active.
  class InterruptedAtTheRegistry < Wt::Pairs
    private

    def write_file(path, content)
      raise Interrupt if path == registry_path

      super
    end
  end

  def test_an_interruption_between_the_directory_and_the_registry_leaves_an_entry_that_the_next_sync_deletes
    needs_ruby "it interrupts the engine in the process of the test"
    kept, gone = trees("kept", "gone")
    synchronized
    id = remove_with_git(gone)
    kept_id = pair_id(kept)

    assert_raises(Interrupt) { InterruptedAtTheRegistry.new(Wt::Repository.discover(@main)).delete_stale }
    refute_path_exists File.join(pairs_dir, id)
    assert_equal [kept_id, id].sort, registered_ids.sort
    assert_equal [kept_id], pair_dirs

    assert_equal [0, "#{deleted_line(gone, id)}\n[OK] #{kept}: synchronization complete\n", ""], wt("sync", dir: kept)
    assert_equal [[kept_id], [kept_id], [kept_id]], [registered_ids, pair_dirs, results.keys]
  end

  def test_the_list_of_worktrees_is_read_under_the_lock
    first = trees("first").first
    synchronized
    File.write(File.join(@state, "config.yml"), "version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nlock_timeout_seconds: 60\n")
    lock = File.join(@state, "sync.lock")
    late = File.join(sandbox, "late")

    File.open(lock, File::RDWR) do |file|
      file.flock(File::LOCK_EX)
      stdin, stdout, stderr, process = Open3.popen3(clean_env, *wt_command("sync", "--all"), chdir: @main,
        unsetenv_others: true)
      @processes << process
      stdin.close
      wait_until { open_by?(process.pid, lock) }
      # Another process adds and registers a worktree while wt waits: this one, which holds the lock.
      add_worktree(@main, late, "--detach")
      pairs = Wt::Pairs.new(Wt::Repository.discover(@main))
      pair = pairs.register(late)

      assert pairs.synchronize(pair, paths: ["memory"]).success?
      assert process.alive?, "wt did not wait for the lock"
      file.flock(File::LOCK_UN)

      assert_equal [0, ""], [process.value.exitstatus, stderr.read]
      out = stdout.read

      refute_includes out, "[DELETED]"
      assert_includes out, "[OK] #{late}: synchronization complete\n"
      assert_equal [pair.id], [pair_id(late)]
      assert_equal [pair_id(first), pair.id].sort, pair_dirs
      assert_equal [pair_id(first), pair.id].sort, registered_ids.sort
    end
  end

  # A worktree created again on the same path, which `wt sync --all` registers by itself (D14): the
  # generation it replaces is deleted at once, with its last result.
  def test_sync_all_deletes_the_generation_that_its_registration_replaces
    tree = trees("tree").first
    synchronized
    old = pair_id(tree)
    git(@main, "worktree", "remove", "--force", tree)
    add_worktree(@main, tree, "--detach")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err]
    id = pair_id(tree)

    refute_equal old, id
    assert_equal [deleted_line(tree, old, "replaced by a new registration"), "[REGISTERED] #{tree}: new pair #{id}",
      "[OK] #{tree}: synchronization complete", "All replicas hold the same files after 1 pass"], out.lines(chomp: true)
    assert_equal [[id], [id], [id]], [registered_ids, pair_dirs, results.keys]
  end

  # Results left by an interruption, of pairs that are not in the registry.
  def test_the_first_sync_forgets_the_results_without_a_pair
    tree = trees("tree").first
    synchronized
    id = pair_id(tree)
    data = JSON.parse(File.read(results_path))
    data["pairs"][UNNAMED] = data["pairs"].fetch(id)
    File.write(results_path, JSON.generate(data))

    assert_equal [0, "[OK] #{tree}: synchronization complete\n", ""], wt("sync", dir: tree)
    assert_equal [id], results.keys
  end

  # No pair runs: only the cleanup writes results.json, which is not JSON.
  def test_a_results_file_that_is_not_json_is_written_again
    File.write(results_path, "not JSON\n")

    code, out, err = wt("sync", dir: @main)

    assert_equal [0, "All replicas hold the same files after 1 pass\n", ""], [code, out, err]
    assert_equal({"version" => 1, "pairs" => {}}, JSON.parse(File.read(results_path)))
  end

  # results.json only reports: a file that wt cannot read never blocks a command that writes, with or
  # without an orphan to delete; it is written again (finding #1 of the review of PR #7).
  def test_a_results_file_that_cannot_be_read_is_written_again
    tree, gone = trees("gone", "tree").reverse
    synchronized
    id = remove_with_git(gone)
    File.chmod(0o000, results_path)

    code, out, err = wt("sync", dir: tree)

    assert_equal [0, ""], [code, err], out
    assert_equal [deleted_line(gone, id), "[OK] #{tree}: synchronization complete"], out.lines(chomp: true)
    assert_equal [pair_id(tree)], results.keys
    File.chmod(0o000, results_path)

    assert_equal [0, "[OK] #{tree}: synchronization complete\n", ""], wt("sync", dir: tree)
    assert_equal "ok", results.fetch(pair_id(tree))["outcome"]
  end

  # The hostile names of the removed worktree reach the registry and the line: a name that is not
  # ASCII and one that is not valid UTF-8, with exe/wt started without a locale.
  def test_orphans_with_hostile_names_are_deleted_without_a_locale
    kept, *gone = trees("kept", "wörk ñ", "w\xE9rk")
    synchronized
    ids = gone.map { remove_with_git(it) }

    code, out, err = wt("sync", dir: kept, env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err]
    assert_equal [*gone.zip(ids).map { deleted_line(*it).b }, "[OK] #{kept}: synchronization complete"],
      out.b.lines(chomp: true)
    assert_equal [[pair_id(kept)], [pair_id(kept)]], [registered_ids, pair_dirs]
  end

  # ICH-738: the files that the last run of a pair with deletions took from the hub stay as copies in
  # state/kept/<id>/ when the worktree is removed with Git and the next command deletes the orphan.
  def test_the_copies_of_the_deletions_of_a_removed_worktree_are_kept
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")
    id = remove_with_git(tree)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    lines = out.lines(chomp: true)

    assert_equal deleted_line(tree, id), lines.first
    assert_equal [kept_line(tree, "handoff.md", id), kept_line(tree, "memory/x.md", id)], lines[1, 2]
    assert_equal ["next\n", "x\n"],
      [File.read(kept_path(id, "handoff.md")), File.read(kept_path(id, "memory/x.md"))]
    refute_path_exists File.join(pairs_dir, id)
  end

  # A noted path whose parent is no longer a directory in the hub is missing there too: lstat says
  # ENOTDIR, not ENOENT. The copy is kept and the orphan goes (finding 1 of the review of PR #16).
  def test_a_noted_path_under_a_parent_that_became_a_file_is_kept
    tree = trees("w1").first
    write_file(@main, "memory/x.md", "x\n")
    write_file(@main, "memory/keep.md", "keep\n")
    synchronized
    propagate_deletions(tree, "memory/x.md")
    id = remove_with_git(tree)
    FileUtils.rm_r(File.join(@main, "memory"))
    write_file(@main, "memory", "now a file\n")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out.lines(chomp: true), kept_line(tree, "memory/x.md", id)
    assert_equal "x\n", File.read(kept_path(id, "memory/x.md"))
    refute_path_exists File.join(pairs_dir, id)
  end

  # The note of the last run with deletions is not replaced by a later run with nothing to do (A1).
  def test_a_later_run_without_deletions_does_not_erase_the_note
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")

    assert_equal [0, ""], wt("sync", "--all", dir: @main).values_at(0, 2)
    id = remove_with_git(tree)
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [kept_line(tree, "handoff.md", id), kept_line(tree, "memory/x.md", id)],
      out.lines(chomp: true).grep(/\A\[KEPT\]/)
    assert_equal "next\n", File.read(kept_path(id, "handoff.md"))
    assert_equal "x\n", File.read(kept_path(id, "memory/x.md"))
  end

  # A worktree created again on the same path gets a new generation: the old one is a retired pair,
  # and its copies stay (A2).
  def test_a_retired_pair_keeps_its_copies
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    synchronized
    propagate_deletions(tree, "handoff.md")
    old = remove_with_git(tree)
    add_worktree(@main, tree, "--detach")

    code, out, err = wt("attach", tree, dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [deleted_line(tree, old, "replaced by a new registration"), kept_line(tree, "handoff.md", old)],
      out.lines(chomp: true).first(2)
    refute_equal old, pair_id(tree)
    assert_equal "next\n", File.read(kept_path(old, "handoff.md"))
    refute_path_exists File.join(pairs_dir, old)
  end

  # `wt remove` has checked that the worktree and the hub are equal: it keeps no copies (A2).
  def test_wt_remove_does_not_keep_copies
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")
    id = pair_id(tree)

    code, out, err = wt("remove", tree, dir: @main)

    assert_equal [0, ""], [code, err], out
    refute_includes out, "[KEPT]"
    assert_includes out, deleted_line(tree, id, "its worktree was removed")
    refute_path_exists File.join(@state, "state", "kept")
    refute_path_exists File.join(pairs_dir, id)
  end

  # A file that the hub has again is not a deletion to keep.
  def test_a_file_the_hub_has_again_is_not_kept
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")
    write_file(@main, "handoff.md", "back\n")
    id = remove_with_git(tree)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [kept_line(tree, "memory/x.md", id)], out.lines(chomp: true).grep(/\A\[KEPT\]/)
    refute_path_exists kept_path(id, "handoff.md")
    assert_equal "x\n", File.read(kept_path(id, "memory/x.md"))
    assert_equal "back\n", File.read(File.join(@main, "handoff.md"))
  end

  def test_json_reports_the_kept_copies
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")
    id = remove_with_git(tree)

    code, out, err = wt("sync", "--all", "--json", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [{"worktree" => tree, "id" => id, "reason" => "orphan", "error" => nil,
                   "kept" => [{"path" => "handoff.md", "copy" => kept_path(id, "handoff.md")},
                     {"path" => "memory/x.md", "copy" => kept_path(id, "memory/x.md")}]}], JSON.parse(out)["deleted"]
  end

  # A move that fails is an error of the pair, which stays; the next command after the permission is
  # back completes the deletion (A5).
  def test_a_failed_move_keeps_the_pair_and_the_next_sync_completes
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    synchronized
    propagate_deletions(tree, "handoff.md")
    id = remove_with_git(tree)
    kept = File.join(@state, "state", "kept")
    FileUtils.mkdir_p(kept)
    File.chmod(0o500, kept)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes err, "Permission denied"
    assert_includes out, "[ERROR] #{tree}: "
    refute_includes out, "[DELETED]"
    assert_equal [id], registered_ids
    assert_path_exists File.join(pairs_dir, id, "backup", "handoff.md")

    File.chmod(0o700, kept)
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [deleted_line(tree, id), kept_line(tree, "handoff.md", id)], out.lines(chomp: true).first(2)
    assert_equal "next\n", File.read(kept_path(id, "handoff.md"))
    refute_path_exists File.join(pairs_dir, id)
  ensure
    File.chmod(0o700, kept) if kept && File.exist?(kept)
  end

  # An interruption after some moves leaves the others to the next command: the copies already moved
  # are not listed again (A5).
  def test_a_partial_move_is_completed_by_the_next_sync
    tree = trees("w1").first
    write_file(@main, "handoff.md", "next\n")
    write_file(@main, "memory/x.md", "x\n")
    synchronized
    propagate_deletions(tree, "handoff.md", "memory/x.md")
    id = remove_with_git(tree)
    moved = kept_path(id, "handoff.md")
    FileUtils.mkdir_p(File.dirname(moved))
    File.rename(File.join(pairs_dir, id, "backup", "handoff.md"), moved)

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal [deleted_line(tree, id), kept_line(tree, "memory/x.md", id)], out.lines(chomp: true).first(2)
    assert_equal ["next\n", "x\n"], [File.read(moved), File.read(kept_path(id, "memory/x.md"))]
    refute_path_exists File.join(pairs_dir, id)
  end

  # An annotation that is not what wt wrote keeps the pair and is an error: a path outside the hub
  # could move a file out of the backup (A5).
  def test_an_invalid_note_keeps_the_pair_and_is_an_error
    tree = trees("w1").first
    synchronized
    id = remove_with_git(tree)
    note = File.join(pairs_dir, id, "hub-deletions.json")
    ["not JSON\n", JSON.generate("version" => 1, "paths" => ["../outside"].pack("m0"))].each do |text|
      File.write(note, text)
      code, out, err = wt("sync", "--all", dir: @main)

      assert_equal 20, code, out
      assert_includes err, "invalid hub deletions"
      assert_includes out, "[ERROR] #{tree}: "
      assert_includes registered_ids, id
      assert_path_exists File.join(pairs_dir, id)
    end

    File.delete(note)
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal deleted_line(tree, id), out.lines(chomp: true).first
    refute_path_exists File.join(pairs_dir, id)
  end

  # The hostile environment of CLAUDE.md: a name of a file that is not valid UTF-8, in a repository
  # and a worktree with a name that is not UTF-8, without a locale.
  def test_kept_copies_with_a_name_that_is_not_utf8_are_deleted_without_a_locale
    hostile = hostile_case(:not_utf8)
    main = hostile.main
    tree = hostile.dir
    assert_equal 0, wt("init", dir: main).first
    state = File.join(main, ".git", "unison")
    name = "memory/caf\xE9.md".b
    hostile_file = File.join(main.b, name)
    FileUtils.mkdir_p(File.dirname(hostile_file))
    File.binwrite(hostile_file, "e\n")
    write_file(main, "memory/keep.md", "keep\n")
    write_file(main, "handoff.md", "next\n")
    code, out, err = wt("sync", "--all", dir: main, env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err], out
    File.delete(File.join(tree.b, "handoff.md"))
    File.delete(File.join(tree.b, name))
    code, out, err = wt("sync", "--all", dir: main, env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err], out
    id = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp
    git(main, "worktree", "remove", "--force", tree)
    code, out, err = wt("sync", "--all", dir: main, env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err], out
    kept = File.join(state.b, "state", "kept", id.b, name)
    assert_equal "e\n", File.binread(kept)
    assert_equal "next\n", File.binread(File.join(state.b, "state", "kept", id, "handoff.md"))
    prefix = "[KEPT] ".b + tree.b + ": ".b
    expected = [
      "[DELETED] ".b + tree.b + ": pair ".b + id.b + " deleted (its worktree is no longer listed by Git)".b,
      prefix + "handoff.md: deleted in the hub by the last run of its pair; copy in ".b +
        File.join(state.b, "state", "kept", id, "handoff.md").b,
      prefix + name + ": deleted in the hub by the last run of its pair; copy in ".b + kept.b
    ]
    assert_equal expected, out.b.lines(chomp: true).first(3)
  end

  def wait_until(seconds = 20)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      flunk "timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
  end
end
