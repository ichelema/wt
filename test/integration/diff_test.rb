# frozen_string_literal: true

require "test_helper"
require "digest"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# `wt diff` (ICH-800; WT_PLAN.md, sections 3 and 5), with real Git worktrees and the real Unison: the
# versions of the last snapshot of an open conflict, compared without a write and without the
# configuration of the user.
class DiffTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /
  MERGE = "merge conflict"
  NO_BASE = "no common base"
  UPDATES = "conflicting updates"
  PROPERTIES = "properties changed on both sides"
  LINKS = "symbolic links changed on both sides"
  NO_COMMON = "  base: none, wt has no common version of the file"
  USAGE = "Usage: wt diff <file> [--worktree <path>]"
  NOT_INITIALIZED = "wt: wt is not initialized in this repository: run 'wt init'\n"

  # Loaded before exe/wt: SIGKILL right after the first replica is renamed.
  KILL_AFTER_FIRST_WRITE = <<~RUBY
    Wt::Resolve.prepend(Module.new do
      private def replace(...)
        super
        Process.kill(:KILL, Process.pid)
      end
    end)
  RUBY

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

  def show(*args, dir: @tree, env: {}) = wt("diff", *args, dir:, env:)

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def manual(path, tree = @tree) = "wt resolve #{Shellwords.escape(path)} --worktree #{Shellwords.escape(tree)} --manual"

  # A first synchronization that registers +tree+ and leaves +files+ on both sides.
  def synchronized(files, tree = @tree)
    files.each { |relative, content| write_file(@main, relative, content) }
    code, out, err = sync(dir: tree)

    assert_equal [0, ""], [code, err], out
  end

  # A `wt sync` that exits with 10 for +path+: the id of its entry.
  def conflict(path, tree = @tree)
    code, out, = sync(dir: tree)

    assert_equal 10, code, out
    conflict_id(path, tree)
  end

  def conflicting(path, tree = @tree, hub: "#{path}, hub\n", worktree: "#{path}, worktree\n")
    write_file(@main, path, hub)
    write_file(tree, path, worktree)
    conflict(path, tree)
  end

  # The output of `wt diff` for the conflict +id+: the lines of the header, of the body, the action.
  def output(path, id, kind, *lines, tree: @tree, action: manual(path, tree))
    ["[CONFLICT] #{tree}: #{path} (#{kind})", "  id: #{id}", *lines, "action: #{action}"].join("\n") + "\n"
  end

  # The difference of one line between two versions of +path+.
  def change(path, from, to, old, new)
    ["--- #{from}/#{path}", "+++ #{to}/#{path}", "@@ -1 +1 @@", "-#{old}", "+#{new}"]
  end

  def test_with_a_base_shows_what_each_side_changed_and_writes_nothing
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    expected = output("memory/a.md", id, MERGE, *change("memory/a.md", "base", "hub", "a", "hub"),
      *change("memory/a.md", "base", "worktree", "a", "worktree"))
    before = frozen

    assert_equal [0, expected, ""], show("memory/a.md")
    assert_equal [0, expected, ""], show("memory/a.md", dir: File.join(@tree, "memory"))
    assert_equal [0, expected, ""], show("memory/a.md", "--worktree", @tree, dir: @main)
    assert_equal [0, expected, ""], show("--worktree", "../tree", "--", "memory/a.md", dir: @main)
    assert_equal before, frozen
  end

  # The context, a file without a final line break and an empty version.
  def test_the_format_is_the_one_of_a_unified_diff
    synchronized("memory/a.md" => (1..9).map { "l#{it}\n" }.join)
    conflicting("memory/a.md", hub: (1..9).map { |n| (n == 5) ? "hub\n" : "l#{n}\n" }.join, worktree: "")
    _, out, = show("memory/a.md")

    assert_includes out, <<~DIFF
      --- base/memory/a.md
      +++ hub/memory/a.md
      @@ -2,7 +2,7 @@ l1
       l2
       l3
       l4
      -l5
      +hub
       l6
       l7
       l8
      --- base/memory/a.md
      +++ worktree/memory/a.md
      @@ -1,9 +0,0 @@
      -l1
    DIFF
    synchronized("memory/b.md" => "b\n") if resolve_root("memory/a.md")
    conflicting("memory/b.md", hub: "hub", worktree: "worktree\n")

    assert_includes show("memory/b.md")[1], "-b\n+hub\n\\ No newline at end of file\n--- base/memory/b.md\n"
  end

  def resolve_root(path)
    assert_equal 0, wt("resolve", path, "--manual", dir: @tree).first
    assert_equal 0, wt("resolve", path, "--root", dir: @tree).first
  end

  def test_without_a_base_compares_the_two_sides
    synchronized("memory/z.md" => "z\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")

    assert_equal [0, output("memory/a.md", id, NO_BASE, NO_COMMON, *change("memory/a.md", "hub", "worktree", "hub", "worktree")), ""],
      show("memory/a.md")
  end

  def test_in_the_hub_the_worktree_must_be_named
    second = tree("second")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, second)
    conflicting("memory/a.md")
    conflicting("memory/a.md", second)

    code, out, err = show("memory/a.md", dir: @main)

    assert_equal [64, ""], [code, out]
    lines = err.lines(chomp: true)

    assert_equal "wt: memory/a.md is in conflict in a linked worktree: name it with --worktree", lines[0]
    assert_equal [@tree, second].map { "  wt diff memory/a.md --worktree #{it}" }.sort, lines[1, 2].sort
    assert_equal USAGE, lines[3]
    assert_includes show("memory/a.md", "--worktree", second)[1], "[CONFLICT] #{second}: memory/a.md"
  end

  def test_a_file_without_an_open_conflict_exits_with_20
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    conflicting("memory/a.md")

    assert_equal [20, "", "wt: no open conflict for memory/b.md in #{@tree}\n"], show("memory/b.md")
    resolve_root("memory/a.md")

    assert_equal [20, "", "wt: the conflict of memory/a.md in #{@tree} is already resolved\n"], show("memory/a.md")
  end

  def test_an_entry_of_a_pair_without_a_usable_worktree
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    pair = pair_id
    git(@main, "worktree", "remove", "--force", @tree)

    assert_equal [20, "", "wt: the conflict of memory/a.md (#{id}) belongs to pair #{pair}, which has no usable worktree " \
                          "(removed, prunable, moved or created again)\n"], show("memory/a.md", "--worktree", @tree, dir: @main)
  end

  # Unison calls no merge helper for a deletion: the registry has no base.
  def test_a_side_that_deleted_the_file
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    File.unlink(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "changed\n")
    File.unlink(File.join(@tree, "memory/b.md"))
    write_file(@main, "memory/b.md", "changed too\n")
    first = conflict("memory/a.md")
    second = conflict_id("memory/b.md")

    assert_equal [0, output("memory/a.md", first, UPDATES, "  hub: no file (deleted, or never there)", "  worktree: a text file, 8 bytes", NO_COMMON), ""],
      show("memory/a.md")
    assert_equal [0, output("memory/b.md", second, UPDATES, "  hub: a text file, 12 bytes", "  worktree: no file (deleted, or never there)", NO_COMMON), ""],
      show("memory/b.md")
  end

  # No byte of a file that is not text reaches stdout, whichever version holds it.
  def test_a_version_that_is_not_text_is_only_described
    synchronized("memory/a.bin" => "a\n", "memory/b.bin" => "b\xFF\x00".b, "memory/c.bin" => "c\xFF\x00".b)
    first = conflicting("memory/a.bin", hub: "hub\n", worktree: "\x00\xFE\e[31m".b)
    second = conflicting("memory/b.bin", hub: "hub\n", worktree: "worktree\n")
    third = conflicting("memory/c.bin", hub: "\xFFhub".b, worktree: "\xFFworktree".b)

    assert_equal [0, output("memory/a.bin", first, "not a text file", "  worktree: not a text file, 7 bytes",
      *change("memory/a.bin", "base", "hub", "a", "hub")), ""], show("memory/a.bin")
    assert_equal [0, output("memory/b.bin", second, "not a text file", "  base: not a text file, 3 bytes",
      *change("memory/b.bin", "hub", "worktree", "hub", "worktree")), ""], show("memory/b.bin")
    assert_equal [0, output("memory/c.bin", third, "not a text file", "  hub: not a text file, 4 bytes",
      "  worktree: not a text file, 9 bytes", "  base: not a text file, 3 bytes"), ""], show("memory/c.bin")
  end

  # The registry keeps the SHA-256 of a target: the text comes from the replica while it is that one.
  def test_symbolic_links_show_their_targets
    synchronized("memory/z.md" => "z\n")
    link = ->(dir, target) { File.join(dir, "memory/l").tap { FileUtils.rm_f(it) }.then { File.symlink(target, it) } }
    link.call(@main, "z.md")
    assert_equal 0, sync.first
    link.call(@main, "hub.md")
    link.call(@tree, "caf\xE9.md")
    id = conflict("memory/l")

    assert_equal [0, output("memory/l", id, LINKS, "  hub: a symbolic link to hub.md", "  worktree: a symbolic link to caf\xE9.md", NO_COMMON).b, ""],
      show("memory/l").then { |code, out, err| [code, out.b, err] }
    link.call(@tree, "other.md")
    _, out, = show("memory/l")

    assert_includes out, "  note: the file changed in the worktree after wt recorded these versions: run 'wt sync', then 'wt diff' again\n"
    assert_includes out, "  worktree: a symbolic link, whose target changed after wt recorded the conflict\n"
  end

  def test_a_directory_deleted_on_one_side
    synchronized("memory/d/a.md" => "a\n", "memory/z.md" => "z\n")
    FileUtils.rm_r(File.join(@tree, "memory/d"))
    write_file(@main, "memory/d/a.md", "changed\n")
    id = conflict("memory/d")

    assert_equal [0, output("memory/d", id, UPDATES, "  hub: a directory", "  worktree: no file (deleted, or never there)", NO_COMMON), ""],
      show("memory/d")
  end

  # The copies of the registry have one mode: without the line the output would say nothing.
  def test_a_conflict_of_permissions
    synchronized("memory/a.md" => "a\n")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))
    id = conflict("memory/a.md")

    assert_equal [0, output("memory/a.md", id, PROPERTIES, NO_COMMON, "  permissions: hub 0600, worktree 0640",
      "  hub and worktree: same content"), ""], show("memory/a.md")
  end

  # Decision of the user of 2026-12-22: the versions of the registry, with a warning.
  def test_a_replica_that_changed_after_the_snapshot
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    shown = [*change("memory/a.md", "base", "hub", "a", "hub"), *change("memory/a.md", "base", "worktree", "a", "worktree")]
    write_file(@tree, "memory/a.md", "newer\n")
    note = ->(where) { "  note: the file changed in the #{where} after wt recorded these versions: run 'wt sync', then 'wt diff' again" }

    assert_equal [0, output("memory/a.md", id, MERGE, note.call("worktree"), *shown), ""], show("memory/a.md")
    File.unlink(File.join(@main, "memory/a.md"))

    assert_equal [0, output("memory/a.md", id, MERGE, note.call("hub and in the worktree"), *shown), ""], show("memory/a.md")
    write_file(@main, "memory/a.md", "hub\n")
    assert_equal 10, sync.first

    assert_equal [0, output("memory/a.md", id, MERGE, *shown.first(9), "+newer"), ""], show("memory/a.md")
  end

  # The copies of the registry are enough to show the conflict: a replica that wt cannot read is one
  # that changed (finding #3 of the review of PR #20).
  def test_a_replica_that_cannot_be_read
    skip "root reads every file" if Process.uid.zero?
    synchronized("memory/a.md" => "a\n", "memory/d/b.md" => "b\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    shown = [*change("memory/a.md", "base", "hub", "a", "hub"), *change("memory/a.md", "base", "worktree", "a", "worktree")]
    note = ->(where) { "  note: the file changed in the #{where} after wt recorded these versions: run 'wt sync', then 'wt diff' again" }
    File.chmod(0o000, File.join(@tree, "memory/a.md"))

    assert_equal [0, output("memory/a.md", id, MERGE, note.call("worktree"), *shown), ""], show("memory/a.md")
    # The directory above the file.
    File.chmod(0o000, File.join(@main, "memory"))

    assert_equal [0, output("memory/a.md", id, MERGE, note.call("hub and in the worktree"), *shown), ""], show("memory/a.md")
    File.chmod(0o755, File.join(@main, "memory"))
    File.chmod(0o644, File.join(@tree, "memory/a.md"))
    # A directory in conflict, with a file that wt cannot read inside.
    write_file(@main, "memory/d/b.md", "hub\n")
    FileUtils.rm_r(File.join(@tree, "memory/d"))
    directory = conflict("memory/d")
    File.chmod(0o000, File.join(@main, "memory/d/b.md"))

    assert_equal [0, output("memory/d", directory, UPDATES, note.call("hub"), "  hub: a directory", "  worktree: no file (deleted, or never there)", NO_COMMON), ""],
      show("memory/d")
  end

  # `wt resolve --manual` after a change adds a snapshot without the base, which the next wt sync brings back.
  def test_a_snapshot_of_manual_without_the_base
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    write_file(@tree, "memory/a.md", "newer\n")
    assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first

    assert_equal [0, output("memory/a.md", id, MERGE, "  note: run 'wt sync' to record the base again", NO_COMMON,
      *change("memory/a.md", "hub", "worktree", "hub", "newer")), ""], show("memory/a.md")
  end

  # The note is a promise about the next `wt sync`, which reads the configuration (finding #4 of the
  # review of PR #20): no merge, a path that is no longer shared, a file that wt cannot read.
  def test_the_base_is_not_promised_when_the_configuration_stops_the_merge
    synchronized("memory/a.md" => "a\n", "CLAUDE.md" => "c\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    write_file(@tree, "memory/a.md", "newer\n")
    assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first
    shown = [NO_COMMON, *change("memory/a.md", "hub", "worktree", "hub", "newer")]
    note = "  note: run 'wt sync' to record the base again"
    {"version: 1\npaths: [memory]\n" => [note], "version: 1\npaths: [memory/a.md]\n" => [note],
     "version: 1\npaths: [memory]\nauto_merge_text: false\n" => [], "version: 1\npaths: [CLAUDE.md, memory/a]\n" => [],
     "version: [\n" => []}.each do |config, lines|
      File.write(File.join(@state, "config.yml"), config)

      assert_equal [0, output("memory/a.md", id, MERGE, *lines, *shown), ""], show("memory/a.md"), config
    end
  end

  # The merge helper alone records a base, and it runs only for two files: the entry had a base, but no
  # `wt sync` brings it back, so `wt diff` must not send there.
  def test_a_base_that_no_synchronization_records_again
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/c.md" => "c\n", "memory/z.md" => "z\n")
    %w[a b c].each { write_file(@main, "memory/#{it}.md", "hub\n") && write_file(@tree, "memory/#{it}.md", "worktree\n") }
    ids = [conflict("memory/a.md"), conflict_id("memory/b.md"), conflict_id("memory/c.md")]
    File.unlink(File.join(@tree, "memory/a.md"), File.join(@tree, "memory/b.md"))
    File.symlink("z.md", File.join(@tree, "memory/b.md"))
    deleted = ["  hub: a text file, 4 bytes", "  worktree: no file (deleted, or never there)", NO_COMMON]
    # Also in the snapshot of --manual, before any synchronization sees the deletion.
    assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first
    assert_equal [0, output("memory/a.md", ids[0], MERGE, *deleted), ""], show("memory/a.md")
    config = File.join(@state, "config.yml")
    File.write(config, File.read(config).sub("auto_merge_text: true", "auto_merge_text: false"))
    write_file(@main, "memory/c.md", "newer\n")
    assert_equal 10, sync.first

    assert_equal [0, output("memory/a.md", ids[0], UPDATES, *deleted), ""], show("memory/a.md")
    assert_equal [0, output("memory/b.md", ids[1], UPDATES, "  hub: a text file, 4 bytes", "  worktree: a symbolic link to z.md", NO_COMMON), ""],
      show("memory/b.md")
    assert_equal [0, output("memory/c.md", ids[2], "contents changed on both sides", NO_COMMON,
      *change("memory/c.md", "hub", "worktree", "newer", "worktree")), ""], show("memory/c.md")
  end

  # `wt sync` waits for the resolution: the way out is the command that completes it.
  def test_an_interrupted_resolution_shows_the_command_that_completes_it
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first

    assert_nil wt_with_patch(KILL_AFTER_FIRST_WRITE, "resolve", "memory/a.md", "--local", dir: @tree).first
    assert_path_exists File.join(conflicts_dir, id, "journal.json")
    assert_equal [0, output("memory/a.md", id, MERGE, "  interrupted: a 'wt resolve' stopped before it finished writing the replicas",
      *change("memory/a.md", "base", "hub", "a", "hub"), *change("memory/a.md", "base", "worktree", "a", "worktree"),
      action: "wt resolve memory/a.md --worktree #{@tree} --local"), ""], show("memory/a.md")
  end

  # `wt diff` is not the analysis that an action asks for.
  def test_an_action_after_wt_diff_still_needs_manual
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    assert_equal 0, show("memory/a.md").first
    before = frozen(File.join(@main, "memory"))

    assert_equal 10, wt("resolve", "memory/a.md", "--root", dir: @tree).first
    assert_nil conflict_entries.fetch(id)["analyzed"]
    assert_equal before, frozen(File.join(@main, "memory"))
  end

  def test_a_copy_of_the_registry_that_was_changed_is_not_shown
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md", hub: "hub\n", worktree: "worktree\n")
    {"hub" => "hub\n", "worktree" => "worktree\n", "base" => "a\n"}.each do |name, content|
      copy = File.join(conflicts_dir, id, "files", Digest::SHA256.hexdigest(content))
      message = "wt: the copy of the #{name} of #{id} in #{conflicts_dir} is missing or was changed: wt cannot show it\n"
      File.write(copy, "changed\n")

      assert_equal [20, "", message], show("memory/a.md")
      File.unlink(copy)

      assert_equal [20, "", message], show("memory/a.md")
      File.write(copy, content)
    end
    assert_equal 0, show("memory/a.md").first
  end

  def test_the_lock_of_another_process_does_not_stop_it
    synchronized("memory/a.md" => "a\n")
    conflicting("memory/a.md")
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_equal 0, show("memory/a.md").first
      # The lock_timeout_seconds of the configuration is 30.
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
    end
  end

  # Section 14, E60: core.autocrlf hides a change of the line ends, and the variables of Git change
  # the context or replace the diff.
  def test_the_configuration_of_the_user_does_not_change_the_output
    synchronized("memory/a.md" => "a\nb\nc\nd\ne\nf\ng\nh\n")
    conflicting("memory/a.md", hub: "a\r\nb\r\nc\r\nd\r\ne\r\nf\r\ng\r\nh\r\n", worktree: "a\nb\nc\nd\nX\nf\ng\nh\n")
    plain = show("memory/a.md")

    assert_equal 0, plain.first
    assert_includes plain[1], "-h\n+a\r\n"
    external = write_file(sandbox, "external", "#!/bin/sh\necho EXTERNAL\n")
    File.chmod(0o755, external)
    settings = <<~CONFIG
      [diff]
        external = #{external}
        noprefix = true
        mnemonicPrefix = true
        context = 0
        interHunkContext = 9
        algorithm = histogram
      [diff "x"]
        textconv = #{external}
        command = #{external}
      [color]
        ui = always
      [core]
        autocrlf = true
        pager = #{external}
    CONFIG
    config = write_file(sandbox, "config/git/config", settings)
    write_file(sandbox, "config/git/attributes", "* diff=x\n")
    write_file(@tree, ".gitattributes", "* -diff\n")
    File.write(File.join(@main, ".git", "config"), settings, mode: "a")
    env = {"GIT_CONFIG_GLOBAL" => config, "XDG_CONFIG_HOME" => File.join(sandbox, "config"), "GIT_CONFIG_NOSYSTEM" => nil,
           "GIT_EXTERNAL_DIFF" => external, "GIT_DIFF_OPTS" => "--unified=0", "GIT_PAGER" => external, "GIT_TRACE" => "1",
           "GIT_ATTR_SOURCE" => "HEAD"}

    code, out, = show("memory/a.md", env:)

    assert_equal plain.first(2), [code, out]
  end

  # WtCommand runs wt with LC_ALL=C: the path and the content, both outside ASCII, meet in one output.
  def test_a_path_and_a_content_that_are_not_ascii
    ["memory/perché.md", "memory/caf\xE9.md"].each do |path|
      synchronized(path => "è\n")
      id = conflicting(path, hub: "ù\n", worktree: "ò\n")
      code, out, err = show(path)

      assert_equal [0, ""], [code, err]
      assert_equal output(path, id, MERGE, *change(path, "base", "hub", "è", "ù"), *change(path, "base", "worktree", "è", "ò"),
        action: "").lines[0...-1].join.b, out.b.lines[0...-1].join
      resolve_root(path)
    end
  end

  def test_a_path_that_begins_with_a_dash
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [memory, -note.md]\n")
    synchronized("-note.md" => "a\n")
    conflicting("-note.md")
    _, out, = show("--", "-note.md")

    assert_includes out, "--- base/-note.md\n+++ hub/-note.md\n"
    assert_equal "action: wt resolve --worktree #{@tree} --manual -- -note.md", out.lines.last.chomp
    assert_includes show("--", "-note.md", dir: @main)[2], "  wt diff --worktree #{@tree} -- -note.md\n"
  end

  # Git sets GIT_DIR for a hook: the pair stays the one of the current directory.
  def test_inherited_git_variables_do_not_change_the_pair
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, other)
    id = conflicting("memory/a.md")
    conflicting("memory/a.md", other)
    env = {"GIT_DIR" => git(other, "rev-parse", "--absolute-git-dir").chomp, "GIT_WORK_TREE" => other}

    assert_includes show("memory/a.md", env:)[1], "  id: #{id}\n"
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»): the conflict of a linked worktree, or one line and 20.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_diff_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      linked = hostile.dir != hostile.main && !hostile.refusal && !hostile.unison_refusal
      if linked
        write_file(hostile.main, "memory/a.md", "a\n")
        assert_equal 0, wt("sync", dir: hostile.dir).first
        write_file(hostile.main, "memory/a.md", "hub\n")
        write_file(hostile.dir, "memory/a.md", "worktree\n")
        assert_equal 10, wt("sync", dir: hostile.dir).first
      end

      code, out, err = wt_in(hostile, "diff", "memory/a.md")

      refute_match BACKTRACE, err.b
      if linked
        assert_equal [0, ""], [code, err]
        assert_includes out.b, [*change("memory/a.md", "base", "hub", "a", "hub"),
          *change("memory/a.md", "base", "worktree", "a", "worktree")].join("\n").b
      else
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal || "no open conflict for memory/a.md")}/, err)
      end
    end
  end

  def test_usage_errors
    [%w[], %w[memory/a.md memory/b.md], %w[memory/a.md --json], %w[memory/a.md --all], %w[memory/a.md --worktree]].each do |args|
      code, out, err = show(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, "#{USAGE}\n", args.inspect
      refute_match BACKTRACE, err
    end
    assert_equal "wt: missing <file>\n", show[2].lines.first
  end

  def test_help_lists_and_shows_diff
    assert_match(/^  diff <file> \[--worktree <path>\] +Show what the main worktree and a linked worktree changed in a conflict$/, wt("help", dir: @main)[1])
    code, out, err = wt("help", "diff", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "#{USAGE}\n"
    assert_includes out, "only --manual marks the versions as analyzed"
    assert_equal [0, out, ""], show("--help")
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")

    assert_equal [20, "", NOT_INITIALIZED], show("memory/a.md", dir: main)
    refute_path_exists File.join(main, ".git", "unison")
  end
end
