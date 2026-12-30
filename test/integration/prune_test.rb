# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# `wt prune` (ICH-883; WT_PLAN.md, sections 3, 5 and 7): it deletes the closed conflicts and the copies that
# wt set aside in state/kept and state/merge-leftovers, and nothing else. Real Git worktrees and the
# real Unison make every one of them.
class PruneTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  USAGE = "Usage: wt prune [--dry-run] [--json]"
  NOTHING = "Nothing to delete\n"
  BACKTRACE = /\.rb:\d+:in /

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = tree("tree")
    @state = File.join(@main, ".git", "unison")
    {"handoff.md" => "next\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n"}.each { |path, text| write_file(@main, path, text) }
    sync
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def prune(*args, dir: @main, env: {}) = wt("prune", *args, dir:, env:)

  def sync(code = 0)
    result = wt("sync", "--all", dir: @main)

    assert_equal code, result.first, result.inspect
    result
  end

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def entry_dir(id) = File.join(conflicts_dir, id)

  def kept_dir = File.join(@state, "state", "kept")

  def leftovers_dir = File.join(@state, "state", "merge-leftovers")

  def children(dir) = Dir.exist?(dir) ? Dir.children(dir).sort : []

  # The state of wt, without what a command under the lock creates and removes, and without the entries +gone+.
  def state(*gone)
    snapshot(@state).reject { |path, _| path == "." || gone.any? { path == it || path.start_with?("#{it}/") } }
      .transform_values { |type, mode, mtime, sha| [type, mode, (mtime unless type == "directory"), sha] }
  end

  # An open conflict on +path+ between the hub and +tree+, with the working copies of --manual. Returns its id.
  def conflict(path = "memory/a.md", tree = @tree)
    write_file(@main, path, "hub #{path}\n")
    write_file(tree, path, "worktree #{path}\n")
    sync(10)
    assert_equal 0, wt("resolve", path, "--manual", dir: tree).first
    conflict_id(path, tree)
  end

  # A conflict that `wt resolve` closed. Returns its id.
  def closed(path = "memory/a.md", tree = @tree)
    id = conflict(path, tree)

    assert_equal 0, wt("resolve", path, "--root", dir: tree).first
    assert_equal "resolved", conflict_entries.fetch(id)["status"]
    id
  end

  # The copies of +paths+, which a worktree deleted before Git removed it. Returns the id of its pair.
  def kept(*paths)
    gone = tree("gone")
    sync
    id = pair_id(gone)
    paths.each { File.delete(File.join(gone, it)) }
    sync
    git(@main, "worktree", "remove", "--force", gone)
    sync
    assert_path_exists File.join(kept_dir, id)
    id
  end

  # A leftover of a merge in the hub, which `wt sync` moves away. Returns the name of its folder.
  def leftover(path = "memory/.unison.merge1-a.md")
    before = children(leftovers_dir)
    write_file(@main, path, "half\n")
    sync
    folders = children(leftovers_dir) - before

    assert_equal 1, folders.size
    folders.first
  end

  # The entries +ids+ in the order of wt: two that a test opens in the same second follow their ids.
  def in_order(*ids) = conflict_entries.slice(*ids).sort_by { |id, data| [data["opened"], id] }.map(&:first)

  def closed_lines(*ids, label: "DELETED")
    in_order(*ids).map do |id|
      path, worktree, time = conflict_entries.fetch(id).values_at("path", "worktree", "resolved")
      "[#{label}] .git/unison/conflicts/#{id}: #{path} of #{worktree}, closed #{time}\n"
    end.join
  end

  def kept_line(id, *paths, label: "DELETED") = "[#{label}] .git/unison/state/kept/#{id}: kept copies of #{paths.join(", ")}\n"

  def leftover_line(folder, path = "memory/.unison.merge1-a.md", root: @main, label: "DELETED")
    "[#{label}] .git/unison/state/merge-leftovers/#{folder}: leftover #{path} of #{root}\n"
  end

  def skipped_line(id, reason, path = "memory/a.md", tree = @tree)
    "[SKIPPED] .git/unison/conflicts/#{id}: #{path} of #{tree}: #{reason}\n"
  end

  OPEN = "the conflict is open"
  MISSING = "the conflict is open, and its pair has no usable worktree (removed, prunable, moved or created again)"
  JOURNAL = "it holds the journal of an interrupted 'wt resolve'"

  def test_it_deletes_what_is_closed_or_set_aside_and_nothing_else
    pair = kept("handoff.md", "memory/b.md")
    folder = leftover
    first = closed
    second = closed("memory/c.md")
    # The working copies of the agent go with the conflict.
    write_file(entry_dir(first), "manual/merged.md", "merged\n")
    lines = closed_lines(first, second) + kept_line(pair, "handoff.md", "memory/b.md") + leftover_line(folder)
    gone = ["conflicts/#{first}", "conflicts/#{second}", "state/kept/#{pair}", "state/merge-leftovers/#{folder}"]
    before = [state(*gone), snapshot(@main).reject { |path, _| path.start_with?(".git/unison") || path == ".git" }, snapshot(@tree)]
    status = wt("status", dir: @main)
    log = wt("log", dir: @main)
    pending = prune("--dry-run")

    assert_equal [0, lines.gsub("[DELETED]", "[PENDING]"), ""], pending
    assert_empty gone.reject { File.exist?(File.join(@state, it)) }

    assert_equal [0, lines, ""], prune
    assert_equal before,
      [state, snapshot(@main).reject { |path, _| path.start_with?(".git/unison") || path == ".git" }, snapshot(@tree)]
    assert_equal [[], [], []], [conflicts_dir, kept_dir, leftovers_dir].map { children(it) }
    assert_equal status, wt("status", dir: @main)
    assert_equal log, wt("log", dir: @main)
    assert_equal [0, "No open conflicts\n", ""], wt("conflicts", "--all", dir: @main)
    assert_includes sync[1], "All replicas hold the same files after 1 pass\n"
    assert_equal [0, NOTHING, ""], prune
  end

  def test_dry_run_deletes_nothing
    kept("handoff.md")
    leftover
    id = closed
    write_file(conflicts_dir, ".new-0123456789abcdef/files/copy", "half\n")
    before = state

    code, out, err = prune("--dry-run")

    assert_equal [0, ""], [code, err]
    assert_equal ["[PENDING]"], out.lines.map { it[/\A\[\w+\]/] }.uniq
    assert_equal before, state
    assert_includes out, closed_lines(id, label: "PENDING")
    code, deleted, err = prune

    assert_equal [0, ""], [code, err]
    assert_equal out.gsub("[PENDING]", "[DELETED]"), deleted
  end

  def test_json_has_the_same_list
    pair = kept("handoff.md")
    folder = leftover
    id = closed
    open = conflict("memory/b.md")
    entry = conflict_entries.fetch(id)
    broken = File.join(conflicts_dir, "c-00000000")
    Dir.mkdir(broken)
    items = [
      {"location" => entry_dir(id), "kind" => "conflict", "id" => id, "worktree" => @tree, "paths" => ["memory/a.md"],
       "closed" => entry["resolved"]},
      {"location" => File.join(kept_dir, pair), "kind" => "kept", "id" => pair, "worktree" => nil, "paths" => ["handoff.md"], "closed" => nil},
      {"location" => File.join(leftovers_dir, folder), "kind" => "leftover", "id" => nil, "worktree" => @main,
       "paths" => ["memory/.unison.merge1-a.md"], "closed" => nil}
    ]
    code, out, err = prune("--dry-run", "--json")
    document = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal [true, 0, nil, true, [], items, []],
      document.values_at("ok", "code", "message", "dry_run", "deleted", "pending", "errors")
    assert_equal [["invalid", nil, broken], ["open", open, entry_dir(open)]],
      document["skipped"].map { it.values_at("reason", "id", "location") }
    assert_equal [@tree, "memory/b.md", OPEN], document["skipped"].last.values_at("worktree", "path", "message")

    code, out, = prune("--json")
    after = JSON.parse(out)

    assert_equal 0, code
    assert_equal [false, items, [], document["skipped"], []], after.values_at("dry_run", "deleted", "pending", "skipped", "errors")
  end

  def test_an_open_conflict_stays_with_its_working_copies
    id = conflict
    write_file(entry_dir(id), "manual/merged.md", "merged\n")
    before = state

    assert_equal [0, skipped_line(id, OPEN) + NOTHING, ""], prune
    assert_equal before, state
    assert_equal 0, wt("resolve", "memory/a.md", "--apply", File.join(entry_dir(id), "manual/merged.md"), dir: @tree).first
    assert_equal "merged\n", File.read(File.join(@main, "memory/a.md"))
  end

  # Decision of the user of 2026-12-30: nothing can close it, and it may hold the only copy of the version of
  # the removed worktree.
  def test_an_open_conflict_without_its_worktree_stays_and_is_named
    id = conflict
    git(@main, "worktree", "remove", "--force", @tree)
    sync
    before = state

    assert_equal [0, skipped_line(id, MISSING) + NOTHING, ""], prune
    assert_equal before, state
    code, out, = wt("conflicts", "--all", dir: @main)

    assert_equal 0, code
    assert_includes out, "[MISSING] #{@tree}: memory/a.md"
    assert_includes out, "  id: #{id}\n"
  end

  # Decision of the user of 2026-12-14: no command touches it.
  def test_an_entry_that_is_not_valid_stays_and_is_named
    id = closed
    other = closed("memory/b.md")
    line = closed_lines(other)
    path = File.join(entry_dir(id), "metadata.json")
    File.write(path, "{not json")
    before = snapshot(entry_dir(id))

    assert_equal [0, "#{line}[SKIPPED] #{path}: not a valid entry; wt leaves it as it is\n", ""], prune
    assert_equal before, snapshot(entry_dir(id))
  end

  def test_an_interrupted_resolution_stays_and_can_be_completed
    id = conflict

    assert_nil wt_at({at: "resolve.replaced", kill: "KILL"}, "resolve", "memory/a.md", "--root", dir: @tree).first
    before = snapshot(entry_dir(id))

    assert_equal [0, skipped_line(id, JOURNAL) + NOTHING, ""], prune
    assert_equal before, snapshot(entry_dir(id))
    assert_equal 0, wt("resolve", "memory/a.md", "--root", dir: @tree).first
    line = closed_lines(id)

    assert_equal [0, line, ""], prune
  end

  # No command of wt leaves it, but the rule does not depend on that.
  def test_a_closed_entry_with_a_journal_stays
    id = closed
    write_file(entry_dir(id), "journal.json", "{}\n")

    assert_equal [0, skipped_line(id, JOURNAL) + NOTHING, ""], prune
    assert_path_exists entry_dir(id)
  end

  # Decision of the user of 2026-12-30: without a worktree no synchronization removes it.
  def test_what_an_interrupted_write_left_in_the_registry_is_deleted
    name = ".new-0123456789abcdef"
    write_file(conflicts_dir, "#{name}/files/copy", "half\n")
    git(@main, "worktree", "remove", "--force", @tree)
    sync

    assert_path_exists File.join(conflicts_dir, name)
    assert_equal [0, "[DELETED] .git/unison/conflicts/#{name}: what an interrupted command left\n", ""], prune
    assert_empty children(conflicts_dir)
  end

  def test_it_works_on_the_whole_repository_from_a_linked_worktree
    other = tree("other")
    sync
    first = closed
    second = closed("memory/b.md", other)
    lines = closed_lines(first, second)
    FileUtils.mkdir_p(File.join(other, "memory"))

    assert_equal [0, lines, ""], prune(dir: File.join(other, "memory"))
    assert_empty children(conflicts_dir)
  end

  def test_the_lock
    id = closed
    config = File.join(@state, "config.yml")
    File.write(config, File.read(config).sub("lock_timeout_seconds: 30", "lock_timeout_seconds: 0"))
    before = state
    File.open(File.join(@state, "sync.lock"), File::RDWR) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      [[], ["--dry-run"]].each do |options|
        code, out, err = prune(*options)

        assert_equal [11, ""], [code, out]
        assert_includes err, "another wt process holds the lock"
      end
      code, out, = prune("--json")

      assert_equal [11, false, 11], [code, *JSON.parse(out).values_at("ok", "code")]
    end
    assert_equal before, state
    assert_path_exists entry_dir(id)
  end

  # A deletion that fails is an error, the others go on, and the next command tries it again.
  def test_a_deletion_that_fails_is_an_error_until_it_succeeds
    pair = kept("handoff.md")
    folder = leftover
    id = closed
    lines = closed_lines(id) + leftover_line(folder)
    File.chmod(0o500, kept_dir)
    stuck = File.join(kept_dir, pair)

    code, out, err = prune

    assert_equal 20, code
    assert out.start_with?(lines), out
    assert_match(/\A\[ERROR\] cannot delete #{Regexp.escape(stuck)}: Permission denied/, out.delete_prefix(lines))
    assert_match(/\Awt: cannot delete #{Regexp.escape(stuck)}: Permission denied/, err)
    assert_equal [[], [pair], []], [conflicts_dir, kept_dir, leftovers_dir].map { children(it) }

    code, out, = prune("--json")
    document = JSON.parse(out)

    assert_equal [20, false, 20, [], [stuck]], [code, *document.values_at("ok", "code", "deleted"), document["errors"].map { it["location"] }]
    assert_equal document["message"], document["errors"].first["message"]
    File.chmod(0o700, kept_dir)

    assert_equal [0, "[DELETED] .git/unison/state/kept/#{pair}: kept copies\n", ""], prune
  ensure
    File.chmod(0o700, kept_dir)
  end

  # The registry that wt cannot change keeps the entry whole.
  def test_an_entry_that_cannot_leave_the_registry_stays_valid
    id = closed
    before = snapshot(entry_dir(id))
    File.chmod(0o500, conflicts_dir)

    code, out, = prune

    assert_equal 20, code
    assert_match(/\A\[ERROR\] cannot delete #{Regexp.escape(entry_dir(id))} \(conflict #{id}\): Permission denied/, out)
    assert_equal before.transform_values(&:last), snapshot(entry_dir(id)).transform_values(&:last)
    assert_equal [0, "No open conflicts\n", ""], wt("conflicts", "--all", dir: @main)
  ensure
    File.chmod(0o700, conflicts_dir)
  end

  # An error after the entry left the registry: what is still there has another name, and the next
  # command deletes it.
  def test_a_deletion_that_stops_halfway_is_completed_by_the_next_command
    id = closed
    code, out, = wt_at({at: "file_utils.rm_r conflict", full: "copy"}, "prune", dir: @main)
    names = children(conflicts_dir)

    assert_equal 20, code
    assert_equal 1, names.size
    assert_match(/\A\.new-\h{16}\z/, names.first)
    assert_match(/\A\[ERROR\] cannot delete #{Regexp.escape(entry_dir(names.first))} \(conflict #{id}\): No space left on device/, out)
    assert_equal [0, "[DELETED] .git/unison/conflicts/#{names.first}: what an interrupted command left\n", ""], prune
    assert_empty children(conflicts_dir)
  end

  # Killed before and after the entry leaves the registry: every entry is whole or not there at all.
  ["registry.withdraw", "file_utils.rm_r conflict"].each_with_index do |point, index|
    define_method(:"test_a_prune_killed_at_#{point.tr(". ", "_")}_leaves_a_valid_registry") do
      first, second = in_order(closed, closed("memory/b.md"))
      line = closed_lines(second)
      pair = kept("handoff.md")

      # The first conflict is deleted, the second one is where the point stops wt.
      assert_nil wt_at({at: point, call: 2, kill: "KILL"}, "prune", dir: @main).first
      refute_path_exists entry_dir(first)
      hidden = children(conflicts_dir).grep(/\A\.new-/)

      assert_equal index, hidden.size
      assert_equal index.zero?, File.exist?(File.join(entry_dir(second), "metadata.json"))
      assert_equal [0, "No open conflicts\n", ""], wt("conflicts", "--all", dir: @main)
      rest = index.zero? ? line : "[DELETED] .git/unison/conflicts/#{hidden.first}: what an interrupted command left\n"

      assert_equal [0, rest + kept_line(pair, "handoff.md"), ""], prune
      assert_empty children(conflicts_dir)
      sync
    end
  end

  # What a link points to is not of wt: neither its content nor its permissions change.
  def test_a_link_is_deleted_and_its_target_stays
    outside = File.join(sandbox, "outside")
    write_file(outside, "sub/secret.md", "outside\n")
    File.chmod(0o500, File.join(outside, "sub"))
    id = closed
    folder = leftover
    pair = kept("handoff.md")
    File.symlink(outside, File.join(entry_dir(id), "manual", "link"))
    File.symlink(outside, File.join(leftovers_dir, folder, "link"))
    File.symlink(outside, File.join(leftovers_dir, "linked"))
    File.symlink(File.join(outside, "sub", "secret.md"), File.join(kept_dir, pair, "link.md"))
    # An entry of the registry that is itself a link to a closed conflict.
    copy = File.join(sandbox, "c-00000000")
    FileUtils.cp_r(entry_dir(id), copy)
    data = JSON.parse(File.read(File.join(copy, "metadata.json")))
    File.write(File.join(copy, "metadata.json"), JSON.generate(data.merge("id" => "c-00000000")))
    File.symlink(copy, entry_dir("c-00000000"))
    before = [snapshot(outside), snapshot(copy)]

    code, out, err = prune

    assert_equal [0, ""], [code, err]
    assert_includes out, "[DELETED] .git/unison/conflicts/c-00000000: a symbolic link; its target stays\n"
    assert_includes out, "[DELETED] .git/unison/state/merge-leftovers/linked: a symbolic link; its target stays\n"
    assert_includes out, kept_line(pair, "handoff.md", "link.md")
    assert_equal before, [snapshot(outside), snapshot(copy)]
    assert_equal [[], [], []], [conflicts_dir, kept_dir, leftovers_dir].map { children(it) }
  end

  def test_a_link_in_the_place_of_a_directory_of_the_state_stops_the_command
    outside = File.join(sandbox, "outside")
    write_file(outside, "secret.md", "outside\n")
    id = closed
    %w[kept merge-leftovers].each do |name|
      link = File.join(@state, "state", name)
      File.symlink(outside, link)
      refused = [20, "", "wt: #{link} is not a directory: wt leaves it as it is\n"]

      assert_equal [refused, refused], [prune, prune("--dry-run")]
      File.unlink(link)
    end

    assert_path_exists entry_dir(id)
    assert_equal ["secret.md"], Dir.children(outside)
  end

  # An interruption of `wt sync` leaves a folder without its metadata, or with a part of it; the temporary
  # copy of a directory can be read-only (section 14, E67).
  def test_leftovers_without_readable_metadata_are_deleted
    leftover
    texts = {"a" => nil, "b" => "", "c" => "{\"version\": 1, \"ro", "d" => "[]", "e" => "{\"root\": 1, \"path\": \"YQ==\"}",
             "f" => "{\"root\": \"not Base64\", \"path\": \"YQ==\"}", "g" => "{\"path\": \"YQ==\"}", "h" => "\xFF"}
    texts.each do |name, text|
      write_file(leftovers_dir, "#{name}/file/sub/copy.md", "copy\n")
      File.write(File.join(leftovers_dir, name, "metadata.json"), text) if text
      File.chmod(0o500, File.join(leftovers_dir, name, "file", "sub"))
    end
    File.write(File.join(leftovers_dir, "stray"), "stray\n")

    code, out, err = prune

    assert_equal [0, ""], [code, err]
    assert_equal [*texts.keys, "stray"].map { "[DELETED] .git/unison/state/merge-leftovers/#{it}: a leftover without its origin\n" },
      out.lines.last(9)
    assert_empty children(leftovers_dir)
  end

  # A directory that wt may not list has no names in its line, and goes all the same.
  def test_kept_copies_that_wt_cannot_list_are_deleted
    pair = kept("memory/b.md")
    File.chmod(0o000, File.join(kept_dir, pair, "memory"))

    assert_equal [0, "[DELETED] .git/unison/state/kept/#{pair}: kept copies\n", ""], prune
    assert_empty children(kept_dir)
  end

  # Decision of the user of 2026-12-30: with a state that wt cannot read, no copy is deleted.
  def test_a_state_that_wt_cannot_read_deletes_nothing
    id = closed
    registry = File.join(@state, "state", "pairs.json")
    text = File.read(registry)
    File.write(registry, "{not json")
    code, out, err = prune

    assert_equal [20, ""], [code, out]
    assert_includes err, registry
    assert_path_exists entry_dir(id)
    File.write(registry, text)
    FileUtils.mkdir_p(kept_dir)
    File.chmod(0o000, kept_dir)
    code, out, err = prune

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot prune the state of wt: Permission denied/, err)
    assert_path_exists entry_dir(id)
  ensure
    File.chmod(0o700, kept_dir)
  end

  def test_inherited_git_variables_do_not_change_the_repository
    id = closed
    foreign = create_repo("foreign")
    git_dir = File.join(foreign, ".git")
    line = closed_lines(id)

    assert_equal [0, line, ""], prune(env: {"GIT_DIR" => git_dir, "GIT_WORK_TREE" => foreign})
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")

    assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], prune(dir: main)
    refute_path_exists File.join(main, ".git", "unison")
  end

  def test_a_removed_current_directory_is_one_line_and_20
    code, out, err = wt_in_a_removed_directory(File.join(@tree, "removed"), "prune")

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot prune the state of wt: No such file or directory.*\n\z/, err)
    refute_match BACKTRACE, err
  end

  def test_usage_and_help
    [["extra"], ["--all"], ["--quiet"], ["--dry"]].each do |args|
      code, out, err = prune(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, USAGE
    end
    code, out, err = wt("help", "prune", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, USAGE
    assert_includes out, "A deleted copy may be the only one left: run 'wt prune --dry-run' first."
    assert_includes wt("help", "compact", dir: @main)[1], "'wt prune'\ndeletes the ones of the closed conflicts"
  end
end
