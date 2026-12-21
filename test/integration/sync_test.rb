# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# `wt sync` of one pair, started in a linked worktree, with real Git worktrees and the real Unison.
class SyncTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  SHARED = %w[CLAUDE.md handoff.md memory].freeze
  USAGE = "Usage: wt sync [--all] [--dry-run] [--json] [--quiet]"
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

  # The snapshot of the shared files of +dir+ alone: the archives of Unison change even in a
  # simulation (E11), and the automatic maintenance that a Git commit starts in the background
  # creates and removes files in .git while the snapshot reads it.
  def shared(dir)
    SHARED.each_with_object({}) do |path, entries|
      full = File.join(dir, path)
      next unless File.symlink?(full) || File.exist?(full)

      stat = File.lstat(full)
      entries[path] = [stat.ftype, stat.mode, stat.mtime, (Digest::SHA256.file(full).hexdigest if stat.file?)]
      snapshot(full).each { |entry, value| entries["#{path}/#{entry}"] = value } if stat.directory?
    end
  end

  # The entries of +shared+ without the modification time of the directories.
  def without_directory_times(entries)
    entries.transform_values { |type, mode, time, sha| [type, mode, (time unless type == "directory"), sha] }
  end

  def read(dir, relative) = File.read(File.join(dir, relative))

  # The command that `wt sync` prints under a conflict with an entry (ICH-742).
  def manual(path) = "wt resolve #{Shellwords.escape(path)} --worktree #{Shellwords.escape(@tree)} --manual"

  def registry_path = File.join(@state, "state", "pairs.json")

  def results_path = File.join(@state, "state", "results.json")

  def registry = File.exist?(registry_path) ? JSON.parse(File.read(registry_path))["pairs"] : []

  # The base of every pair: the archives with their dates, the registry with their fingerprint, and
  # whether a copy of a simulation is left (E34).
  def bases
    archives = Dir.glob(File.join(@state, "pairs", "*", "ar*")).sort.to_h { [it, [File.binread(it), File.mtime(it)]] }
    [archives, registry, File.exist?(File.join(@state, "tmp"))]
  end

  def marker(tree = @tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  # Writes +files+ ({ relative => content }) in every directory of +dirs+.
  def write_files(files, *dirs)
    dirs.each { |dir| files.each { |relative, content| write_file(dir, relative, content) } }
  end

  # A first synchronization that registers the worktree and leaves +files+ on both sides.
  def synchronized(files)
    write_files(files, @main)
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    files.each { |relative, content| assert_equal content, read(@tree, relative), relative }
  end

  # T03
  def test_a_change_in_the_hub_reaches_the_worktree
    synchronized("memory/a.md" => "a\n", "CLAUDE.md" => "rules\n")
    write_file(@main, "memory/a.md", "a, edited in the hub\n")
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr]
    assert_equal "[OK] #{@tree}: synchronization complete\n", stdout
    assert_equal ["a, edited in the hub\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal "rules\n", read(@tree, "CLAUDE.md")
  end

  # T04
  def test_a_change_in_the_worktree_reaches_the_hub
    synchronized("memory/a.md" => "a\n", "handoff.md" => "next\n")
    write_file(@tree, "handoff.md", "next, edited in the worktree\n")
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr]
    assert_equal "[OK] #{@tree}: synchronization complete\n", stdout
    assert_equal ["next, edited in the worktree\n"] * 2, [read(@main, "handoff.md"), read(@tree, "handoff.md")]
    assert_equal "a\n", read(@main, "memory/a.md")
  end

  # T05
  def test_additions_and_deletions_reach_the_other_side_also_in_a_subdirectory
    synchronized("memory/keep.md" => "keep\n", "memory/b.md" => "b\n", "memory/sub/y.md" => "y\n")
    write_file(@tree, "memory/sub/x.md", "x\n")
    File.delete(File.join(@tree, "memory/b.md"))
    write_file(@main, "memory/sub/z/h.md", "h\n")
    File.delete(File.join(@main, "memory/sub/y.md"))
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    [@main, @tree].each do |dir|
      assert_equal "x\n", read(dir, "memory/sub/x.md"), dir
      assert_equal "h\n", read(dir, "memory/sub/z/h.md"), dir
      refute_path_exists File.join(dir, "memory/b.md")
      refute_path_exists File.join(dir, "memory/sub/y.md")
      assert_equal "keep\n", read(dir, "memory/keep.md"), dir
    end
    assert_equal shared(@main).transform_values { it.values_at(0, 3) }, shared(@tree).transform_values { it.values_at(0, 3) }
  end

  # T06
  def test_the_same_change_on_both_sides_is_not_a_conflict
    synchronized("memory/a.md" => "a\n")
    write_files({"memory/a.md" => "the same edit\n", "memory/new.md" => "the same file\n"}, @main, @tree)
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr]
    assert_equal "[OK] #{@tree}: synchronization complete\n", stdout
    [@main, @tree].each do |dir|
      assert_equal "the same edit\n", read(dir, "memory/a.md")
      assert_equal "the same file\n", read(dir, "memory/new.md")
    end
  end

  # T29: a rewrite in place with the same size and the old modification time is still a change.
  def test_t29_wt_sync_propagates_an_in_place_rewrite_with_the_same_size_and_mtime
    synchronized("memory/a.md" => "aaaa\n")
    path = File.join(@main, "memory/a.md")
    time = File.mtime(path)
    size = File.size(path)
    File.write(path, "bbbb\n")
    File.utime(time, time, path)
    assert_equal [size, time], [File.size(path), File.mtime(path)]

    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    assert_equal "[OK] #{@tree}: synchronization complete\n", stdout
    assert_equal ["bbbb\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # T08
  def test_different_changes_of_the_same_file_are_a_conflict_and_the_rest_is_synchronized
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    write_file(@main, "memory/a.md", "a, hub version\n")
    write_file(@tree, "memory/a.md", "a, worktree version\n")
    write_file(@tree, "memory/b.md", "b, edited\n")
    status, stdout, stderr = sync

    assert_equal 10, status
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (merge conflict)", "  id: #{conflict_id("memory/a.md")}",
      "  action: #{manual("memory/a.md")}", "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], stdout.lines(chomp: true)
    assert_equal CONFLICT_MESSAGE, stderr
    assert_equal "a, hub version\n", read(@main, "memory/a.md")
    assert_equal "a, worktree version\n", read(@tree, "memory/a.md")
    assert_equal ["b, edited\n"] * 2, [read(@main, "memory/b.md"), read(@tree, "memory/b.md")]
  end

  # T09: delete/modify in both directions and add/add, after a synchronization. memory/keep.md stays,
  # or the deletions would empty memory/ and stop on confirmbigdel (E30).
  def test_delete_modify_and_add_add_are_conflicts_and_no_side_loses_a_file
    synchronized("memory/keep.md" => "keep\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n")
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, edited in the worktree\n")
    write_file(@main, "memory/b.md", "b, edited in the hub\n")
    File.delete(File.join(@tree, "memory/b.md"))
    write_file(@main, "memory/c.md", "c, hub\n")
    write_file(@tree, "memory/c.md", "c, worktree\n")
    hub = shared(@main)
    tree = shared(@tree)
    status, stdout, stderr = sync

    assert_equal 10, status, stdout
    lines = stdout.lines(chomp: true)

    assert_includes lines, "[CONFLICT] #{@tree}: memory/a.md (conflicting updates)"
    assert_includes lines, "[CONFLICT] #{@tree}: memory/b.md (conflicting updates)"
    assert_includes lines, "[CONFLICT] #{@tree}: memory/c.md (no common base)"
    assert_includes lines, "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"
    assert_equal CONFLICT_MESSAGE, stderr
    # The merge of memory/c.md creates and removes the files of Unison next to it in the hub, the
    # first root (section 14, E44): only the modification time of memory/ changes there.
    assert_equal without_directory_times(hub), without_directory_times(shared(@main))
    assert_equal tree, shared(@tree)
  end

  # Unison refuses to empty a whole shared path in one replica (WT_PLAN.md, section 4).
  def test_emptying_a_shared_directory_in_the_hub_stops_on_confirmbigdel
    synchronized("memory/a.md" => "a\n", "memory/sub/b.md" => "b\n")
    FileUtils.rm_rf(Dir.glob("*", base: File.join(@main, "memory")).map { File.join(@main, "memory", it) })
    tree = shared(@tree)
    status, stdout, stderr = sync

    assert_equal 20, status
    error = stdout.lines(chomp: true).grep(/\A\[ERROR\] /)

    assert_equal 1, error.size, stdout
    assert_includes error.first, "[ERROR] #{@tree}: "
    assert_includes error.first, "confirmbigdel"
    assert_equal "wt: synchronization failed\n", stderr
    assert_equal tree, shared(@tree)
    assert_equal ["a.md", "sub"], Dir.children(File.join(@tree, "memory")).sort
  end

  # T05 on a shared path that is a single file: confirmbigdel takes its deletion for an emptied
  # path (section 14, E32), and the decision of the user of 2026-12-13 lets it propagate.
  def test_the_deletion_of_a_shared_path_that_is_a_file_reaches_the_other_side
    synchronized("handoff.md" => "next\n", "CLAUDE.md" => "rules\n", "memory/a.md" => "a\n")
    File.delete(File.join(@tree, "handoff.md"))
    write_file(@tree, "memory/a.md", "a2\n")

    status, stdout, stderr = sync("--dry-run")

    assert_equal [0, ""], [status, stderr], stdout
    assert_includes stdout, "[PENDING] #{@tree}: delete handoff.md\n"
    assert_path_exists File.join(@main, "handoff.md")

    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    refute_path_exists File.join(@main, "handoff.md")
    assert_equal "a2\n", read(@main, "memory/a.md")
    File.delete(File.join(@main, "CLAUDE.md"))

    assert_equal [0, ""], sync.values_at(0, 2)
    refute_path_exists File.join(@tree, "CLAUDE.md")
  end

  # A worktree that loses every shared path at once (git clean -fdx removes the ignored files) keeps
  # the protection of confirmbigdel: nothing is deleted in the hub (decision of the user of 2026-12-13).
  def test_a_worktree_that_loses_every_shared_path_keeps_the_protection
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md]\n")
    synchronized("CLAUDE.md" => "rules\n", "handoff.md" => "next\n")
    git(@tree, "clean", "-fdxq")

    status, stdout, = sync

    assert_equal 20, status, stdout
    assert_includes stdout, "confirmbigdel"
    assert_equal ["rules\n", "next\n"], [read(@main, "CLAUDE.md"), read(@main, "handoff.md")]
  end

  # T09 on a shared path that is a single file: once confirmbigdel lets it through, a deletion on
  # one side and a change on the other are a conflict, as in memory/.
  def test_delete_modify_of_a_shared_path_that_is_a_file_is_a_conflict
    synchronized("CLAUDE.md" => "rules\n", "memory/a.md" => "a\n")
    File.delete(File.join(@main, "CLAUDE.md"))
    write_file(@tree, "CLAUDE.md", "rules 2\n")
    write_file(@tree, "memory/a.md", "a2\n")

    status, stdout, = sync

    assert_equal 10, status, stdout
    assert_includes stdout, "[CONFLICT] #{@tree}: CLAUDE.md (conflicting updates)\n"
    assert_equal "rules 2\n", read(@tree, "CLAUDE.md")
    refute_path_exists File.join(@main, "CLAUDE.md")
    assert_equal "a2\n", read(@main, "memory/a.md")
  end

  # Permissions changed in two ways on the two sides are a conflict of Unison (section 14, E32).
  def test_permissions_changed_on_both_sides_are_a_conflict
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))
    write_file(@tree, "memory/b.md", "b2\n")

    status, stdout, = sync

    assert_equal 10, status, stdout
    assert_includes stdout, "[CONFLICT] #{@tree}: memory/a.md (properties changed on both sides)\n"
    assert_equal [0o600, 0o640], [@main, @tree].map { File.stat(File.join(it, "memory/a.md")).mode & 0o777 }
    assert_equal "b2\n", read(@main, "memory/b.md")
  end

  # T17: the branch of a linked worktree tracks shared paths that the hub does not track.
  def test_a_path_tracked_only_in_the_branch_of_the_worktree_stops_before_any_write
    write_file(@main, "memory/a.md", "a\n")
    branch = add_worktree(@main, File.join(sandbox, "branch"), "-b", "feature")
    write_file(branch, "memory/x.md", "x\n")
    write_file(branch, "CLAUDE.md", "rules\n")
    # info/exclude lists the shared paths: only a forced add tracks them.
    git(branch, "add", "-f", "--", "memory/x.md", "CLAUDE.md")
    git(branch, "commit", "-q", "-m", "track shared paths")
    hub = shared(@main)
    tree = shared(branch)
    status, stdout, stderr = sync(dir: branch)

    assert_equal [20, ""], [status, stdout]
    assert_equal ["wt: invalid paths in the allowlist:",
      "  CLAUDE.md: is tracked by Git in #{branch}",
      "  memory: contains files tracked by Git in #{branch}"], stderr.lines(chomp: true)
    assert_equal hub, shared(@main)
    assert_equal tree, shared(branch)
    assert_empty registry
    refute_path_exists marker(branch)
  end

  def test_a_path_tracked_in_the_hub_stops_before_any_write
    write_file(@main, "memory/a.md", "a\n")
    write_file(@main, "CLAUDE.md", "rules\n")
    git(@main, "add", "-f", "--", "CLAUDE.md")
    git(@main, "commit", "-q", "-m", "track CLAUDE.md")
    hub = shared(@main)
    tree = shared(@tree)
    status, stdout, stderr = sync

    assert_equal [20, ""], [status, stdout]
    assert_equal ["wt: invalid paths in the allowlist:", "  CLAUDE.md: is tracked by Git"], stderr.lines(chomp: true)
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    assert_empty registry
    refute_path_exists marker
  end

  # A Git repository inside a shared path is not synchronized (decision of the user of 2026-12-13).
  def test_a_git_repository_inside_a_shared_path_stops_before_any_write
    [@main, @tree].each do |root|
      other = (root == @main) ? @tree : @main
      nested = File.join(root, "memory/tool")
      write_file(@main, "memory/a.md", "a\n")
      git(sandbox, "init", "-q", nested)
      hub = shared(@main)
      tree = shared(@tree)
      status, stdout, stderr = sync

      assert_equal [20, ""], [status, stdout], root
      assert_equal "wt: #{root}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it\n",
        stderr
      assert_equal hub, shared(@main)
      assert_equal tree, shared(@tree)
      refute_path_exists File.join(other, "memory/tool")
      assert_empty registry
      FileUtils.rm_rf(nested)
    end
  end

  def test_a_symbolic_link_as_a_shared_path_in_the_worktree_stops_before_any_write
    write_file(@main, "CLAUDE.md", "rules\n")
    write_file(@tree, "rules.md", "rules\n")
    File.symlink("rules.md", File.join(@tree, "CLAUDE.md"))
    hub = shared(@main)
    tree = shared(@tree)
    status, stdout, stderr = sync

    assert_equal [20, ""], [status, stdout]
    assert_equal ["wt: invalid paths in the allowlist:", "  CLAUDE.md: is a symbolic link in #{@tree}"],
      stderr.lines(chomp: true)
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    assert_empty registry
  end

  def git_state(dir)
    [git(dir, "rev-parse", "HEAD"), git(dir, "branch", "--show-current"), git(dir, "diff"),
      git(dir, "diff", "--cached"), git(dir, "status", "--porcelain")]
  end

  # T24: wt never touches the tracked code, the index or the branch of either worktree.
  def test_the_tracked_code_the_index_and_the_branch_stay_as_they_are
    commit_file(@main, "src/app.rb", "v1\n")
    commit_file(@main, "README", "readme\n")
    tree = add_worktree(@main, File.join(sandbox, "work"), "-b", "work")
    [@main, tree].each do |dir|
      write_file(dir, "src/app.rb", "changed in #{dir}\n")
      write_file(dir, "README", "staged in #{dir}\n")
      git(dir, "add", "README")
    end
    write_file(@main, "memory/a.md", "a\n")
    before = [git_state(@main), git_state(tree)]

    assert_equal 0, sync(dir: tree).first
    # A file of the worktree alone would keep it from the registration (D14): it comes after.
    write_file(tree, "handoff.md", "next\n")
    status, stdout, stderr = sync(dir: tree)

    assert_equal [0, ""], [status, stderr], stdout
    assert_equal before, [git_state(@main), git_state(tree)]
    assert_equal ["a\n", "next\n"], [read(tree, "memory/a.md"), read(@main, "handoff.md")]
    assert_equal ["changed in #{tree}\n", "staged in #{@main}\n"], [read(tree, "src/app.rb"), read(@main, "README")]
  end

  # T38
  def test_dry_run_shows_the_pending_changes_and_changes_no_replica
    synchronized("memory/keep.md" => "keep\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n",
      "memory/c.md" => "c\n", "memory/d.md" => "d\n")
    write_file(@tree, "memory/a.md", "a, worktree\n")
    write_file(@tree, "memory/t.md", "t\n")
    File.delete(File.join(@tree, "memory/b.md"))
    write_file(@main, "memory/c.md", "c, hub\n")
    write_file(@main, "memory/h.md", "h\n")
    File.delete(File.join(@main, "memory/d.md"))
    hub = shared(@main)
    tree = shared(@tree)
    results = File.read(results_path)
    results_mtime = File.mtime(results_path)
    base = bases
    status, stdout, stderr = sync("--dry-run")

    assert_equal [0, ""], [status, stderr], stdout
    assert_equal ["update memory/a.md", "delete memory/b.md", "update memory/c.md", "delete memory/d.md",
      "create memory/h.md", "create memory/t.md"].map { "[PENDING] #{@tree}: #{it}" }.sort,
      stdout.lines(chomp: true).sort
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    assert_equal [results, results_mtime], [File.read(results_path), File.mtime(results_path)]
    assert_equal base, bases

    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    [@main, @tree].each do |dir|
      assert_equal %w[a.md c.md h.md keep.md t.md], Dir.children(File.join(dir, "memory")).sort, dir
      assert_equal ["a, worktree\n", "c, hub\n"], [read(dir, "memory/a.md"), read(dir, "memory/c.md")]
    end
  end

  def test_dry_run_with_a_pending_conflict_exits_with_10_and_changes_no_replica
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/c.md" => "c\n")
    # A delete/modify stays a conflict; a change of contents on both sides is a merge that wt sync will try.
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, worktree\n")
    write_file(@tree, "memory/b.md", "b, worktree\n")
    write_file(@main, "memory/c.md", "c, hub\n")
    write_file(@tree, "memory/c.md", "c, worktree\n")
    hub = shared(@main)
    tree = shared(@tree)
    results = File.read(results_path)
    base = bases
    status, stdout, stderr = sync("--dry-run")

    assert_equal 10, status
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (conflicting updates)",
      "[PENDING] #{@tree}: merge memory/c.md", "[PENDING] #{@tree}: update memory/b.md"], stdout.lines(chomp: true)
    assert_equal CONFLICT_MESSAGE, stderr
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    assert_equal results, File.read(results_path)
    assert_equal base, bases
  end

  def assert_registered(stdout)
    id = stdout[/\A\[REGISTERED\] #{Regexp.escape(@tree)}: new pair (\h{16})\n/, 1]

    assert id, stdout
    assert_equal "#{id}\n", File.read(marker)
    assert_equal [{"id" => id, "worktree" => [@tree].pack("m0")}], registry.map { it.slice("id", "worktree") }
    id
  end

  def test_a_worktree_without_shared_files_is_registered_and_receives_the_copies
    write_files({"CLAUDE.md" => "rules\n", "memory/a.md" => "a\n"}, @main)
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr]
    id = assert_registered(stdout)

    assert_equal ["[REGISTERED] #{@tree}: new pair #{id}", "[OK] #{@tree}: synchronization complete"],
      stdout.lines(chomp: true)
    assert_equal ["rules\n", "a\n"], [read(@tree, "CLAUDE.md"), read(@tree, "memory/a.md")]
  end

  def test_a_worktree_with_identical_copies_is_registered
    write_files({"CLAUDE.md" => "rules\n", "memory/a.md" => "a\n"}, @main, @tree)
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr]
    assert_registered(stdout)
    assert_equal ["rules\n", "a\n"], [read(@tree, "CLAUDE.md"), read(@tree, "memory/a.md")]
  end

  def assert_unregistered(reason)
    hub = shared(@main)
    tree = shared(@tree)
    status, stdout, stderr = sync

    assert_equal 10, status
    assert_equal ["[UNREGISTERED] #{@tree}: #{reason}",
      "  action: wt attach #{Shellwords.escape(@tree)}"], stdout.lines(chomp: true)
    assert_equal "wt: a worktree with its own shared files is not registered: run 'wt attach' for it\n", stderr
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    refute_path_exists marker
    assert_empty registry
  end

  # D14: wt does not choose between the files of the hub and the files of the worktree.
  def test_a_worktree_with_a_file_that_differs_from_the_hub_is_not_registered
    write_file(@main, "memory/a.md", "a, hub\n")
    write_files({"CLAUDE.md" => "rules\n"}, @main, @tree)
    write_file(@tree, "memory/a.md", "a, worktree\n")
    assert_unregistered("its shared files differ from the hub: memory/a.md")
  end

  def test_a_worktree_with_a_file_that_the_hub_does_not_have_is_not_registered
    write_files({"memory/a.md" => "a\n"}, @main, @tree)
    write_file(@tree, "memory/only.md", "only in the worktree\n")
    assert_unregistered("its shared files differ from the hub: memory/only.md")
  end

  # The action is a command to copy into a shell: a shell must get back the path, also when it is
  # not ASCII, in the text and in the JSON document.
  def test_the_attach_command_gives_back_a_path_that_is_not_ascii
    tree = add_worktree(@main, File.join(sandbox, "università è"), "--detach")
    write_file(tree, "memory/only.md", "only in the worktree\n")

    status, stdout, = wt("sync", dir: tree)
    action = stdout.lines(chomp: true).grep(/\A  action: /).first.to_s.delete_prefix("  action: ")
    _, json, = wt("sync", "--json", dir: tree)

    assert_equal 10, status, stdout
    assert_equal action, JSON.parse(json)["unregistered"].first["action"]
    shell, = Open3.capture2("/bin/sh", "-c", "printf %s #{action.delete_prefix("wt attach ")}")

    assert_equal tree, shell.force_encoding(Encoding::UTF_8)
  end

  # D14 compares the permissions too: Unison would see a conflict of properties on every run.
  def test_a_worktree_with_a_copy_that_has_other_permissions_is_not_registered
    write_files({"memory/a.md" => "a\n"}, @main, @tree)
    File.chmod(0o600, File.join(@tree, "memory/a.md"))
    File.chmod(0o644, File.join(@main, "memory/a.md"))
    assert_unregistered("the permissions differ from the hub: memory/a.md")
  end

  # Sets +mode+ on +relative+ in +dir+ and checks that it holds: without the group of the file the
  # kernel drops the setgid bit with no error.
  def set_mode(dir, relative, mode)
    path = File.join(dir, relative)
    File.chmod(mode, path)

    assert_equal format("%o", mode), format("%o", File.lstat(path).mode & 0o7777), path
  end

  # ICH-723 and section 14, E50: Unison compares the permissions with the mask 0o1777, so a setgid
  # or setuid bit on one side only is no difference, and Unison does not copy it.
  def test_a_worktree_that_differs_from_the_hub_only_by_setgid_or_setuid_is_registered
    write_files({"memory/d/a.md" => "a\n", "memory/b.md" => "b\n"}, @main, @tree)
    set_mode(@main, "memory/d", 0o2755)
    set_mode(@tree, "memory/d", 0o755)
    set_mode(@main, "memory/b.md", 0o4644)
    set_mode(@tree, "memory/b.md", 0o644)

    status, stdout, stderr = wt("status", dir: @main)

    assert_equal [0, ""], [status, stderr], stdout
    refute_includes stdout, "[UNREGISTERED]"
    status, stdout, stderr = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [status, stderr], stdout
    assert_registered(stdout)
    assert_equal [0o2755, 0o755, 0o4644, 0o644],
      [[@main, "memory/d"], [@tree, "memory/d"], [@main, "memory/b.md"], [@tree, "memory/b.md"]].map { File.lstat(File.join(*it)).mode & 0o7777 }
  end

  # The sticky bit is in the mask of Unison: on one side only it stays a difference.
  def test_a_worktree_that_differs_from_the_hub_by_the_sticky_bit_is_not_registered
    write_files({"memory/d/a.md" => "a\n"}, @main, @tree)
    set_mode(@main, "memory/d", 0o1755)
    set_mode(@tree, "memory/d", 0o755)
    assert_unregistered("the permissions differ from the hub: memory/d")
  end

  def test_dry_run_on_a_clean_worktree_without_a_pair_registers_nothing
    write_files({"CLAUDE.md" => "rules\n", "memory/a.md" => "a\n"}, @main)
    hub = shared(@main)
    tree = shared(@tree)
    status, stdout, stderr = sync("--dry-run")

    assert_equal [0, ""], [status, stderr]
    assert_equal ["[PENDING] #{@tree}: not registered yet; wt sync will register it",
      "[PENDING] #{@tree}: create CLAUDE.md", "[PENDING] #{@tree}: create memory/a.md"],
      stdout.lines(chomp: true)
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    refute_path_exists marker
    assert_empty registry
    assert_empty Dir.children(File.join(@state, "pairs"))
    refute_path_exists results_path
  end

  # The first synchronization of a generation is a union: what the worktree lacks is not deleted.
  def test_the_first_synchronization_deletes_nothing_in_the_hub
    write_files({"memory/a.md" => "a\n"}, @main, @tree)
    write_files({"memory/b.md" => "b\n", "handoff.md" => "next\n", "memory/sub/c.md" => "c\n"}, @main)
    hub = shared(@main)
    status, stdout, stderr = sync

    assert_equal [0, ""], [status, stderr], stdout
    assert_equal hub, shared(@main)
    assert_equal({"memory/a.md" => "a\n", "memory/b.md" => "b\n", "handoff.md" => "next\n", "memory/sub/c.md" => "c\n"},
      %w[memory/a.md memory/b.md handoff.md memory/sub/c.md].to_h { [it, read(@tree, it)] })
  end

  def results = JSON.parse(File.read(results_path))

  def test_the_result_of_the_pair_is_saved_for_wt_status
    synchronized("memory/a.md" => "a\n")
    id = registry.first["id"]
    entry = results["pairs"].fetch(id)

    assert_equal 1, results["version"]
    assert_equal [id], results["pairs"].keys
    assert_match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/, entry["time"])
    assert_equal({"worktree" => [@tree].pack("m0"), "outcome" => "ok", "code" => 0, "conflicts" => [], "errors" => []},
      entry.except("time"))

    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(@tree, "memory/a.md", "a, worktree\n")

    assert_equal 10, sync.first
    entry = results["pairs"].fetch(id)

    assert_equal({"worktree" => [@tree].pack("m0"), "outcome" => "conflict", "code" => 10,
                   "conflicts" => [{"path" => ["memory/a.md"].pack("m0"), "reason" => "merge conflict"}],
                   "errors" => []}, entry.except("time"))
  end

  def test_json_prints_one_document_and_nothing_on_stderr
    write_file(@main, "memory/a.md", "a\n")
    status, stdout, stderr = sync("--json")

    assert_equal [0, ""], [status, stderr]
    document = JSON.parse(stdout)
    pair = document["pairs"].first

    assert_equal [true, 0, false, false, nil], document.values_at("ok", "code", "all", "dry_run", "message")
    assert_equal [@tree, registry.first["id"], true, false, "ok", [], [], []],
      pair.values_at("worktree", "id", "registered", "would_register", "outcome", "conflicts", "errors", "pending")
    assert_equal [1, [], []], [document["pairs"].size, document["unregistered"], document["skipped"]]

    write_file(@tree, "memory/a.md", "a, worktree\n")
    status, stdout, stderr = sync("--json", "--dry-run")

    assert_equal [0, ""], [status, stderr]
    pair = JSON.parse(stdout)["pairs"].first

    assert_equal ["pending", [{"path" => "memory/a.md", "change" => "update"}]], pair.values_at("outcome", "pending")

    write_file(@main, "memory/a.md", "a, hub\n")
    status, stdout, stderr = sync("--json")

    assert_equal [10, ""], [status, stderr]
    document = JSON.parse(stdout)

    assert_equal [false, 10, "unresolved conflict: the conflicting paths were left as they are"],
      document.values_at("ok", "code", "message")
    assert_equal ["conflict", [{"path" => "memory/a.md", "reason" => "merge conflict", "id" => conflict_id("memory/a.md"),
                                "action" => manual("memory/a.md")}]],
      document["pairs"].first.values_at("outcome", "conflicts")
  end

  def test_quiet_prints_only_what_needs_an_action
    write_file(@main, "memory/a.md", "a\n")

    assert_equal [0, "", ""], sync("--quiet")
    assert_equal "a\n", read(@tree, "memory/a.md")

    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(@tree, "memory/a.md", "a, worktree\n")
    status, stdout, stderr = sync("--quiet")

    assert_equal 10, status
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (merge conflict)", "  id: #{conflict_id("memory/a.md")}",
      "  action: #{manual("memory/a.md")}", "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], stdout.lines(chomp: true)
    assert_equal CONFLICT_MESSAGE, stderr
  end

  def test_a_held_lock_stops_after_the_timeout_without_any_write
    File.write(File.join(@state, "config.yml"),
      "version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nmax_passes: 5\n" \
      "lock_timeout_seconds: 0\nauto_merge_text: true\n")
    write_file(@main, "memory/a.md", "a\n")
    hub = shared(@main)
    tree = shared(@tree)
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      status, stdout, stderr = sync

      assert_equal [11, ""], [status, stdout]
      assert_includes stderr, "another wt process holds the lock"
    end
    assert_equal hub, shared(@main)
    assert_equal tree, shared(@tree)
    assert_empty registry
  end

  # A check that stops the pair before Unison is the last result of the pair, as with --all: wt
  # status must not show the success before it (decision of the user of 2026-12-13).
  def test_an_error_before_unison_is_the_last_result_of_the_pair
    synchronized("memory/a.md" => "a\n")
    id = File.read(marker).chomp
    git(@tree, "init", "-q", "memory/tool")

    assert_equal 20, sync.first
    result = results["pairs"][id]

    assert_equal ["error", 20], result.values_at("outcome", "code")
    assert_includes result["errors"].first["reason"], "is a Git repository inside a shared path"
  end

  # With --json an error that stops wt before any pair is a JSON document too: a hook reads stdout.
  def test_json_prints_a_document_also_for_an_error_that_stops_wt
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [memory]\nlock_timeout_seconds: 0\n")
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      status, stdout, stderr = sync("--json")

      assert_equal [11, ""], [status, stderr]
      document = JSON.parse(stdout)

      assert_equal [false, 11], document.values_at("ok", "code")
      assert_includes document["message"], "another wt process holds the lock"
    end
    git(@tree, "init", "-q", "memory/tool")
    status, stdout, stderr = sync("--json")

    assert_equal [20, ""], [status, stderr]
    assert_includes JSON.parse(stdout)["message"], "is a Git repository inside a shared path"
    assert_equal [64, ""], sync("--json", "extra").values_at(0, 1), "a usage error stays on stderr"
  end

  def test_sync_needs_wt_init_and_takes_no_arguments
    plain = create_repo("plain")
    tree = add_worktree(plain, File.join(sandbox, "plain-tree"), "--detach")

    assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], wt("sync", dir: tree)
    refute_path_exists File.join(plain, ".git", "unison")

    status, stdout, stderr = sync("extra")

    assert_equal [64, ""], [status, stdout]
    assert_equal ["wt: unexpected argument 'extra'", USAGE, "Run 'wt help' for more information."], stderr.lines(chomp: true)
    assert_empty registry
  end

  def test_help_shows_the_options_of_sync
    [%w[help sync], %w[sync --help]].each do |args|
      status, stdout, stderr = wt(*args, dir: @tree)

      assert_equal [0, ""], [status, stderr], args.join(" ")
      assert_equal USAGE, stdout.lines(chomp: true).first
      %w[--all --dry-run --json --quiet].each { assert_includes stdout, it }
    end
  end
end
