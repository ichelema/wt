# frozen_string_literal: true

require "test_helper"
require "digest"
require "json"
require "rbconfig"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# `wt resolve` (ICH-742; WT_PLAN.md, sections 3 and 5, «Risoluzione da parte dell'agente»), with
# real Git worktrees and the real Unison: the choice of the entry, the forms that only read, the
# actions that write both replicas, and the recovery of an interrupted resolution (T14, T21).
class ResolveTest < Minitest::Test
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
  USAGE = "Usage: wt resolve <file> [--worktree <path>] [--manual | --apply <merged-file> | --root | --local] [--json]"
  NOT_INITIALIZED = "wt is not initialized in this repository: run 'wt init'"
  TEMPORARY = /\A\.unison\.wt-\h{16}\.unison\.tmp\z/

  # Loaded before exe/wt: SIGKILL right after the first replica is renamed, or before it.
  KILL_AFTER_FIRST_WRITE = <<~RUBY
    Wt::Resolve.prepend(Module.new do
      private def replace(...)
        super
        Process.kill(:KILL, Process.pid)
      end
    end)
  RUBY
  KILL_BEFORE_FIRST_WRITE = "Wt::Resolve.prepend(Module.new { private def replace(...) = Process.kill(:KILL, Process.pid) })\n"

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

  def resolve(*args, dir: @tree, env: {}) = wt("resolve", *args, dir:, env:)

  # Runs wt resolve with +code+ loaded before exe/wt; a run that ends measures its coverage.
  def resolve_with_patch(code, *args, dir: @tree)
    patch = write_file(sandbox, "patch.rb", "require \"wt\"\n#{code}")
    run_clean(RbConfig.ruby, *WtCommand::COVERAGE_OPTIONS, "-I", File.join(WtCommand::ROOT, "lib"), "-r", patch,
      File.join(WtCommand::ROOT, "exe", "wt"), "resolve", *args, dir:)
  end

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def read(dir, relative) = File.binread(File.join(dir, relative))

  def sha(content) = Digest::SHA256.hexdigest(content)

  def mode(dir, relative) = File.lstat(File.join(dir, relative)).mode & 0o7777

  def octal(dir, relative) = format("%04o", mode(dir, relative))

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def entry_data(id) = conflict_entries.fetch(id)

  def files_dir(id) = File.join(conflicts_dir, id, "files")

  def kept(id) = Dir.children(files_dir(id)).sort

  def manual_dir(id) = File.join(conflicts_dir, id, "manual")

  def journal(id) = File.join(conflicts_dir, id, "journal.json")

  # The command `wt resolve` for +path+ in the pair of +tree+, as wt prints it.
  def command(path, *options, tree: @tree) = ["wt resolve", Shellwords.escape(path), "--worktree", Shellwords.escape(tree), *options].join(" ")

  # The actions that the forms without an action print.
  def actions(path, tree: @tree, manual: true)
    [*(["--manual"] if manual), "--apply <merged-file>", "--root", "--local"].map { "  action: #{command(path, it, tree:)}" }
  end

  def resolved_line(path, id, option, tree: @tree) = "[RESOLVED] #{tree}: #{path} (#{id}): written with #{option}; the conflict is closed"

  # Type, mode, modification and change time and content of every entry under +dir+: two equal
  # snapshots mean that nothing was created, removed, rewritten or touched in between.
  def frozen(dir)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: dir).sort.to_h do |entry|
      path = File.join(dir, entry)
      stat = File.lstat(path)
      [entry, [stat.ftype, stat.mode, stat.mtime, stat.ctime, (Digest::SHA256.file(path).hexdigest if stat.file?)]]
    end
  end

  # The shared directory of the hub and of +trees+.
  def replicas(*trees) = [@main, @tree, *trees].map { frozen(File.join(it, "memory")) }

  def write_files(files, *dirs)
    dirs.each { |dir| files.each { |relative, content| write_file(dir, relative, content) } }
  end

  # A first synchronization that registers +tree+ and leaves +files+ on both sides.
  def synchronized(files, tree = @tree)
    write_files(files, @main)
    code, out, err = sync(dir: tree)

    assert_equal [0, ""], [code, err], out
  end

  # A conflict of contents on +path+, which a synchronized +tree+ holds: the id of its entry.
  def conflicting(path, tree = @tree, hub: "#{path}, hub\n", worktree: "#{path}, worktree\n")
    write_file(@main, path, hub)
    write_file(tree, path, worktree)
    code, out, = sync(dir: tree)

    assert_equal 10, code, out
    conflict_id(path, tree)
  end

  def manual(path, dir: @tree, env: {})
    code, out, err = resolve(path, "--manual", dir:, env:)

    assert_equal [0, ""], [code, err], out
    out
  end

  def merged_file(content, name = "merged.md") = File.join(sandbox, name).tap { File.binwrite(it, content) }

  # The candidate of the merge helper for one line changed on both sides.
  def candidate(hub, base, worktree) = "<<<<<<< hub\n#{hub}||||||| base\n#{base}=======\n#{worktree}>>>>>>> worktree\n"

  # Criterion 2: the state of the conflict and the actions, from the worktree, from a directory
  # below it and from the hub with --worktree; nothing is written, not even a time of a file.
  def test_without_an_action_shows_the_conflict_and_writes_nothing
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    expected = ["[CONFLICT] #{@tree}: memory/a.md (#{MERGE})", "  id: #{id}", "  opened: #{entry_data(id)["opened"]}",
      "  hub: file, mode #{octal(@main, "memory/a.md")}, sha256 #{sha("memory/a.md, hub\n")}",
      "  worktree: file, mode #{octal(@tree, "memory/a.md")}, sha256 #{sha("memory/a.md, worktree\n")}",
      "  base: kept", "  candidate: kept", "  snapshot 1 analyzed: no: run --manual before an action",
      *actions("memory/a.md")].join("\n") + "\n"
    before = frozen(sandbox)

    assert_equal [0, expected, ""], resolve("memory/a.md")
    assert_equal [0, expected, ""], resolve("memory/a.md", dir: File.join(@tree, "memory"))
    assert_equal [0, expected, ""], resolve("memory/a.md", "--worktree", @tree, dir: @main)
    assert_equal [0, expected, ""], resolve("memory/a.md", "--worktree", "../tree", dir: @main)
    assert_equal before, frozen(sandbox)
  end

  # Criterion 1: in the hub, or for a file in conflict in two pairs, the worktree must be named.
  def test_in_the_hub_the_worktree_must_be_named
    second = tree("second")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, second)
    first_id = conflicting("memory/a.md")
    second_id = conflicting("memory/a.md", second)

    code, out, err = resolve("memory/a.md", dir: @main)

    assert_equal [64, ""], [code, out]
    lines = err.lines(chomp: true)

    assert_equal "wt: memory/a.md is in conflict in a linked worktree: name it with --worktree", lines[0]
    assert_equal ["  #{command("memory/a.md")}", "  #{command("memory/a.md", tree: second)}"].sort, lines[1, 2].sort
    assert_equal USAGE, lines[3]
    assert_equal 64, resolve("memory/a.md", "--manual", dir: @main).first
    assert_includes resolve("memory/a.md")[1], "  id: #{first_id}\n"
    assert_includes resolve("memory/a.md", dir: second)[1], "  id: #{second_id}\n"
    assert_includes resolve("memory/a.md", "--worktree", second)[1], "  id: #{second_id}\n"
    assert_includes resolve("memory/a.md", "--worktree", @tree, dir: @main)[1], "  id: #{first_id}\n"
    # The hub without an open entry for the file: nothing to choose.
    assert_equal [20, "", "wt: no open conflict for memory/b.md\n"], resolve("memory/b.md", dir: @main)
  end

  def test_an_entry_open_only_in_another_worktree
    second = tree("second")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, second)
    conflicting("memory/a.md", second)
    message = "wt: no open conflict for memory/a.md in #{@tree}; it is open in #{second}: name that worktree with --worktree\n"

    assert_equal [20, "", message], resolve("memory/a.md")
    assert_equal [20, "", message], resolve("memory/a.md", "--manual")
  end

  def test_a_resolved_entry_and_a_file_without_conflict
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    id = conflicting("memory/a.md")
    write_file(@tree, "memory/a.md", "memory/a.md, hub\n")

    assert_equal 0, sync.first
    assert_equal "resolved", entry_data(id)["status"]
    resolved = "wt: the conflict of memory/a.md in #{@tree} is already resolved\n"

    assert_equal [20, "", resolved], resolve("memory/a.md")
    assert_equal [20, "", resolved], resolve("memory/a.md", "--root")
    assert_equal [20, "", "wt: no open conflict for memory/b.md in #{@tree}\n"], resolve("memory/b.md")

    broken = conflicting("memory/b.md")
    File.write(File.join(conflicts_dir, broken, "metadata.json"), "{not json")

    assert_equal [20, "", "wt: no open conflict for memory/b.md in #{@tree}; 'wt conflicts' lists entries that wt cannot read\n"],
      resolve("memory/b.md")
  end

  # The entries of a pair without a usable worktree stay open ([MISSING]): nothing can write them.
  def test_an_entry_of_a_pair_without_a_usable_worktree
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    pair = pair_id
    git(@main, "worktree", "remove", "--force", @tree)
    message = "wt: the conflict of memory/a.md (#{id}) belongs to pair #{pair}, which has no usable worktree " \
              "(removed, prunable, moved or created again)\n"

    assert_equal [20, "", message], resolve("memory/a.md", "--worktree", @tree, dir: @main)
    assert_equal [20, "", message], resolve("memory/a.md", "--worktree", @tree, "--manual", dir: @main)
    assert_equal [20, "", message], resolve("memory/a.md", "--worktree", @tree, "--root", dir: @main)
  end

  # Criterion 3 and the decisions of the user of 2026-12-18: working copies with the extension of
  # the file, the snapshot marked as analyzed, the replicas untouched.
  def test_manual_writes_working_copies_and_marks_the_snapshot
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    untouched = replicas

    out = manual("memory/a.md")

    folder = manual_dir(id)
    copies = %w[hub worktree base candidate].to_h { [it, File.join(folder, "#{it}.md")] }

    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (#{MERGE})", "  id: #{id}", "  opened: #{entry_data(id)["opened"]}",
      *copies.map { |name, path| "  #{name}: #{path}" }, *actions("memory/a.md", manual: false)], out.lines(chomp: true)
    assert_equal ["memory/a.md, hub\n", "memory/a.md, worktree\n", "a\n", candidate("memory/a.md, hub\n", "a\n", "memory/a.md, worktree\n")],
      copies.values.map { File.binread(it) }
    assert_equal [0o600] * 4, copies.values.map { File.stat(it).mode & 0o777 }
    assert_equal %w[base.md candidate.md hub.md worktree.md], Dir.children(folder).sort
    assert_equal [0, 1], entry_data(id).values_at("analyzed", "snapshots").then { [it[0], it[1].size] }
    assert_equal untouched, replicas
    assert_includes resolve("memory/a.md")[1], "  snapshot 1 analyzed: yes\n"

    # An agent that edits a working copy harms no backup.
    File.write(copies["hub"], "edited by the agent\n")

    assert_equal "memory/a.md, hub\n", File.binread(File.join(files_dir(id), sha("memory/a.md, hub\n")))

    # A copy of the registry that an agent changed is copied again from the replica.
    File.write(File.join(files_dir(id), sha("memory/a.md, hub\n")), "changed by the agent\n")
    manual("memory/a.md")

    assert_equal ["memory/a.md, hub\n"] * 2, [File.join(files_dir(id), sha("memory/a.md, hub\n")), copies["hub"]].map { File.binread(it) }

    # A replica changed since the last synchronization: a new snapshot without the base and the
    # candidate, a note, and only the copies of that snapshot.
    write_file(@tree, "memory/a.md", "worktree, changed\n")

    out = manual("memory/a.md")

    assert_includes out, "  note: a replica changed after the last synchronization: wt added a snapshot of the replicas as they " \
                         "are, without the base and the candidate of the merge; run 'wt sync' to merge them again\n"
    assert_includes out, "  hub: #{copies["hub"]}\n  worktree: #{copies["worktree"]}\n  base: none\n  candidate: none\n"
    data = entry_data(id)

    assert_equal [2, 1], [data["snapshots"].size, data["analyzed"]]
    refute data["snapshots"].last.key?("base")
    refute data["snapshots"].last.key?("candidate")
    assert_equal %w[hub.md worktree.md], Dir.children(folder).sort
    assert_equal ["memory/a.md, hub\n", "worktree, changed\n"], [copies["hub"], copies["worktree"]].map { File.binread(it) }
    assert_equal ["memory/a.md, hub\n", "worktree, changed\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # An add/add has no base and no candidate: --manual makes none. A name without an extension gives
  # copies without one.
  # Finding #3 of the review of PR #12: --manual replaces only its own copies; a draft of the agent
  # in manual/ stays, with the same snapshot and with a new one.
  def test_manual_keeps_the_other_files_of_the_folder
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    draft = write_file(manual_dir(id), "merged.md", "draft\n")
    manual("memory/a.md")

    assert_equal "draft\n", File.read(draft)
    write_file(@tree, "memory/a.md", "worktree, again\n")

    assert_equal 10, sync.first
    manual("memory/a.md")

    assert_equal "draft\n", File.read(draft)
    assert_equal %w[base.md candidate.md hub.md merged.md worktree.md], Dir.children(manual_dir(id)).sort
  end

  # Findings #3 and #4 of the targeted review of PR #12: every file of the agent in manual/ stays,
  # also a name that is not UTF-8 or that looks like a temporary file of wt; the temporary file that
  # a killed --manual left in the entry goes.
  def test_manual_keeps_every_draft_and_removes_only_its_own_leftovers
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    drafts = ["caf\xE9.md".b, ".tmp-0123456789abcdef"].map { write_file(manual_dir(id), it, "draft\n") }
    leftover = write_file(File.join(conflicts_dir, id), ".manual-0123456789abcdef.tmp", "half")
    manual("memory/a.md")

    assert_equal ["draft\n"] * 2, drafts.map { File.read(it) }
    assert_equal ["base.md", "candidate.md", "caf\xE9.md".b, "hub.md", "worktree.md", ".tmp-0123456789abcdef"].sort,
      Dir.children(manual_dir(id)).map(&:b).sort
    refute_path_exists leftover
  end

  # Finding #9 of the review of PR #12: a copy whose name with the extension would pass NAME_MAX
  # (255 bytes) keeps the name of its version alone.
  def test_manual_with_a_long_extension
    name = "memory/a.#{"b" * 247}"
    synchronized(name => "a\n")
    write_file(@main, name, "hub\n")
    write_file(@tree, name, "worktree\n")

    assert_equal 10, sync.first
    id = conflict_id(name)
    code, out, err = resolve(name, "--manual")

    assert_equal [0, ""], [code, err], out
    assert_equal ["hub.#{"b" * 247}", "worktree"], Dir.children(manual_dir(id)).sort
    assert_equal ["hub\n", "worktree\n"], Dir.children(manual_dir(id)).sort.map { File.read(File.join(manual_dir(id), it)) }
  end

  def test_manual_without_a_base_and_a_candidate
    synchronized("memory/keep.md" => "keep\n")
    id = conflicting("memory/c", hub: "c, hub\n", worktree: "c, worktree\n")

    assert_equal NO_BASE, entry_data(id)["kind"]
    out = manual("memory/c")

    assert_includes out, "  hub: #{File.join(manual_dir(id), "hub")}\n  worktree: #{File.join(manual_dir(id), "worktree")}\n" \
                         "  base: none\n  candidate: none\n"
    assert_equal %w[hub worktree], Dir.children(manual_dir(id)).sort
  end

  # T14 (decision of the user of 2026-12-18): a replica changed after --manual is never written
  # over; the action adds a snapshot and exits with 10, and the same command again still refuses.
  def test_t14_a_file_changed_after_manual_is_not_overwritten
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    write_file(@tree, "memory/a.md", "changed after --manual\n")
    merged = merged_file("merged\n")

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [10, "wt: a replica changed after the snapshot that --manual showed: wt wrote nothing and added a snapshot; " \
                      "run 'wt sync', then '#{command("memory/a.md", "--manual")}', and analyze again\n"], [code, err]
    assert_includes out, "  snapshot 2 analyzed: no: run --manual before an action\n"
    data = entry_data(id)

    assert_equal [2, 0, "open"], [data["snapshots"].size, data["analyzed"], data["status"]]
    assert_equal sha("changed after --manual\n"), data["snapshots"].last.dig("worktree", "sha256")
    assert_equal ["memory/a.md, hub\n", "changed after --manual\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    refute_includes kept(id), sha("merged\n")
    refute_path_exists journal(id)
    untouched = replicas

    code, _, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [10, "wt: an action writes only the versions that 'wt resolve --manual' showed last: run " \
                      "'#{command("memory/a.md", "--manual")}' first; wt wrote nothing\n"], [code, err]
    assert_equal 2, entry_data(id)["snapshots"].size
    assert_equal untouched, replicas
  end

  # T14: a wt sync between --manual and the action adds a snapshot that the agent never saw.
  def test_t14_a_synchronization_between_manual_and_the_action
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    write_file(@tree, "memory/a.md", "changed after --manual\n")

    assert_equal 10, sync.first
    assert_equal 2, entry_data(id)["snapshots"].size
    untouched = replicas
    message = "wt: an action writes only the versions that 'wt resolve --manual' showed last: run " \
              "'#{command("memory/a.md", "--manual")}' first; wt wrote nothing\n"

    [["--root"], ["--local"], ["--apply", merged_file("merged\n")]].each do |action|
      assert_equal [10, message], resolve("memory/a.md", *action).values_at(0, 2), action.inspect
    end
    assert_equal untouched, replicas

    manual("memory/a.md")
    code, out, err = resolve("memory/a.md", "--local")

    assert_equal [0, ""], [code, err]
    assert_equal resolved_line("memory/a.md", id, "--local"), out.lines(chomp: true).first
    assert_equal ["changed after --manual\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # T14: an action needs --manual first, also when the replicas did not change.
  # Finding #2 of the review of PR #12: a --manual that fails does not mark its snapshot as analyzed.
  def test_t14_a_manual_that_fails_does_not_allow_an_action
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    write_file(@tree, "memory/a.md", "worktree, again\n")

    assert_equal 10, sync.first
    File.chmod(0o500, manual_dir(id))
    code, = resolve("memory/a.md", "--manual")

    assert_equal 20, code
    assert_equal 0, entry_data(id)["analyzed"]
    code, _, err = resolve("memory/a.md", "--root")

    assert_equal 10, code
    assert_includes err, "showed last"
    assert_equal ["memory/a.md, hub\n", "worktree, again\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  ensure
    File.chmod(0o700, manual_dir(id)) if id
  end

  # Finding #2 of the targeted review of PR #12: a --manual whose output never reaches the agent
  # marks nothing, on the first snapshot and on a new one, in text and in JSON.
  def test_t14_a_manual_that_cannot_print_does_not_allow_an_action
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    full = ->(*args) { run_clean("/bin/sh", "-c", 'exec "$@" > /dev/full', "sh", *wt_command("resolve", "memory/a.md", *args), dir: @tree) }

    [[], ["--json"]].each do |json|
      code, _, err = full.call("--manual", *json)

      assert_equal 20, code, json.inspect
      assert_includes err, "cannot write to stdout"
      assert_nil entry_data(id)["analyzed"], json.inspect
    end
    manual("memory/a.md")
    write_file(@tree, "memory/a.md", "worktree, again\n")
    assert_equal 10, sync.first
    [[], ["--json"]].each do |json|
      assert_equal 20, full.call("--manual", *json).first, json.inspect
      assert_equal 0, entry_data(id)["analyzed"], json.inspect
    end
    code, _, err = resolve("memory/a.md", "--root")

    assert_equal 10, code
    assert_includes err, "showed last"
    assert_equal ["memory/a.md, hub\n", "worktree, again\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # Finding #3 of the review of f3f7f9f: the marker cannot be written after the report is printed.
  # stdout keeps one report, stderr says that the snapshot is not marked, and an action stays refused.
  def test_t14_a_marker_that_cannot_be_written_after_the_report
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    patch = "Wt::ConflictRegistry.prepend(Module.new { def mark_analyzed(*) = raise(Errno::ENOSPC, \"metadata.json\") })\n"
    message = "wt: the copies of memory/a.md are written, but wt could not mark the snapshot as analyzed (No space left on " \
              "device - metadata.json): an action needs 'wt resolve --manual' again\n"

    code, out, err = resolve_with_patch(patch, "memory/a.md", "--manual")

    assert_equal [20, message], [code, err]
    assert_includes out, "  hub: "
    code, out, err = resolve_with_patch(patch, "memory/a.md", "--manual", "--json")

    assert_equal [20, message, 1], [code, err, out.lines.size]
    assert_equal "manual", JSON.parse(out)["action"]
    assert_nil entry_data(id)["analyzed"]
    assert_equal 10, resolve("memory/a.md", "--root").first
    assert_equal ["memory/a.md, hub\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  def test_t14_an_action_without_manual_writes_nothing
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    untouched = replicas
    registry = frozen(conflicts_dir)
    message = "wt: an action writes only the versions that 'wt resolve --manual' showed last: run " \
              "'#{command("memory/a.md", "--manual")}' first; wt wrote nothing\n"

    [["--root"], ["--local"], ["--apply", merged_file("merged\n")]].each do |action|
      code, out, err = resolve("memory/a.md", *action)

      assert_equal [10, message], [code, err], action.inspect
      assert_includes out, "  snapshot 1 analyzed: no: run --manual before an action\n"
    end
    assert_equal untouched, replicas
    assert_equal registry, frozen(conflicts_dir)
    assert_nil entry_data(id)["analyzed"]
  end

  # Criteria 5, 7, 10 and 11: the merged file reaches both replicas with the permissions of the hub
  # (decision of the user of 2026-12-18), it is kept in the entry, and the entry closes.
  def test_apply_writes_both_replicas_and_closes_the_entry
    write_files({"memory/a.md" => "a\n", "memory/b.md" => "b\n"}, @main)
    File.chmod(0o640, File.join(@main, "memory/a.md"))
    assert_equal 0, sync.first
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    merged = merged_file("merged\n")
    File.chmod(0o600, merged)

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err]
    assert_equal [resolved_line("memory/a.md", id, "--apply"), "[OK] #{@tree}: synchronization complete",
      "[OK] #{@tree}: synchronization complete", "All replicas hold the same files after 1 pass"], out.lines(chomp: true)
    assert_equal [["merged\n", 0o640]] * 2, [@main, @tree].map { [read(it, "memory/a.md"), mode(it, "memory/a.md")] }
    data = entry_data(id)

    assert_equal "resolved", data["status"]
    assert_equal "merged\n", File.binread(File.join(files_dir(id), sha("merged\n")))
    assert_includes kept(id), sha("memory/a.md, worktree\n")
    refute_path_exists journal(id)
    [@main, @tree].each { assert_empty Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: it), it }
    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync
    assert_equal [0, "No open conflicts\n", ""], wt("conflicts", dir: @tree)
  end

  # In a conflict of permissions the hub wins (decision of the user of 2026-12-18).
  def test_apply_writes_the_permissions_of_the_hub
    synchronized("memory/a.md" => "a\n")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))
    code, out, = sync

    assert_equal 10, code
    assert_includes out, "memory/a.md (#{PROPERTIES})"
    id = conflict_id("memory/a.md")
    manual("memory/a.md")
    merged = merged_file("a, merged\n")
    File.chmod(0o644, merged)

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal [["a, merged\n", 0o600]] * 2, [@main, @tree].map { [read(it, "memory/a.md"), mode(it, "memory/a.md")] }
  end

  # Criterion 5: a marker line that neither version has, also with a CR, is refused before anything
  # is written, not even in files/; a marker line that a version has, with or without its CR, passes.
  def test_apply_refuses_a_conflict_marker_that_no_version_has
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    conflicting("memory/a.md")
    b = conflicting("memory/b.md", hub: "title\nhub\n", worktree: "title\r\n=======\r\nworktree\r\n")
    manual("memory/a.md")
    manual("memory/b.md")
    state = frozen(@state)
    untouched = replicas

    {"memory/a.md" => ["<<<<<<< ours\n", "<<<<<<< ours\r\n", "=======\n", ">>>>>>> theirs\n", "||||||| base\n"],
     "memory/b.md" => [">>>>>>> theirs\r\n"]}.each do |path, markers|
      markers.each do |marker|
        merged = merged_file("title\n#{marker}merged\n")

        assert_equal [20, "", "wt: #{merged} holds a conflict marker that neither version has (#{marker.chomp}): wt wrote nothing\n"],
          resolve(path, "--apply", merged), marker.inspect
      end
    end
    missing = File.join(sandbox, "missing.md")

    assert_equal [20, "", "wt: cannot read #{missing}: No such file or directory @ rb_sysopen - #{missing}\n"],
      resolve("memory/a.md", "--apply", missing)
    assert_equal [20, "", "wt: #{sandbox} is not a regular file\n"], resolve("memory/a.md", "--apply", sandbox)
    assert_equal state, frozen(@state)
    assert_equal untouched, replicas

    merged = merged_file("title\n=======\nmerged\n")
    code, out, err = resolve("memory/b.md", "--apply", merged)

    # memory/a.md is still in conflict: the synchronization after the writes exits with 10.
    assert_equal 10, code, err
    assert_equal resolved_line("memory/b.md", b, "--apply"), out.lines(chomp: true).first
    assert_equal ["title\n=======\nmerged\n"] * 2, [read(@main, "memory/b.md"), read(@tree, "memory/b.md")]
  end

  # Criterion 5 and the rule of ICH-740: the syntax is checked only when every version passes it.
  def test_apply_checks_the_syntax_of_json_and_yaml
    synchronized("memory/a.json" => "{\"a\": 1}\n", "memory/b.json" => "{\"b\": 1}\n", "memory/c.yml" => "c: 1\n")
    a = conflicting("memory/a.json", hub: "{\"a\": 2}\n", worktree: "{\"a\": 3}\n")
    b = conflicting("memory/b.json", hub: "{not json\n", worktree: "{\"b\": 3}\n")
    conflicting("memory/c.yml", hub: "c: 2\n", worktree: "c: 3\n")
    %w[memory/a.json memory/b.json memory/c.yml].each { manual(it) }
    untouched = replicas

    [["memory/a.json", "{\"a\": 4,}\n", "JSON"], ["memory/a.json", "{\"a\": 4, \"a\": 5}\n", "JSON"],
      ["memory/c.yml", "c: [\n", "YAML"]].each do |path, content, kind|
      merged = merged_file(content, "merged#{File.extname(path)}")

      assert_equal [20, "", "wt: #{merged} is not valid #{kind}: wt wrote nothing\n"], resolve(path, "--apply", merged), content
    end
    assert_equal untouched, replicas

    # The hub was not valid JSON: the merged file is not checked.
    code, out, = resolve("memory/b.json", "--apply", merged_file("{still not json\n", "merged.json"))

    assert_equal 10, code
    assert_equal resolved_line("memory/b.json", b, "--apply"), out.lines(chomp: true).first
    assert_equal ["{still not json\n"] * 2, [read(@main, "memory/b.json"), read(@tree, "memory/b.json")]

    code, out, = resolve("memory/a.json", "--apply", merged_file("{\"a\": 4}\n", "merged.json"))

    assert_equal 10, code
    assert_equal resolved_line("memory/a.json", a, "--apply"), out.lines(chomp: true).first
  end

  # Criterion 5: --apply never deletes; an empty file is written, without the syntax check.
  def test_an_empty_merged_file_writes_an_empty_file
    synchronized("memory/a.json" => "{\"a\": 1}\n")
    id = conflicting("memory/a.json", hub: "{\"a\": 2}\n", worktree: "{\"a\": 3}\n")
    manual("memory/a.json")

    code, out, err = resolve("memory/a.json", "--apply", merged_file("", "merged.json"))

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.json", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["", ""], [read(@main, "memory/a.json"), read(@tree, "memory/a.json")]
    assert_equal 0, sync.first
  end

  # A delete/modify where the hub deleted the file. memory/keep.md stays: a deletion that empties
  # memory/ stops on confirmbigdel, with no entry (E43g).
  def deleted_in_the_hub
    synchronized("memory/keep.md" => "keep\n", "memory/a.md" => "a\n")
    File.delete(File.join(@main, "memory/a.md"))
    write_file(@tree, "memory/a.md", "a, worktree\n")
    File.chmod(0o640, File.join(@tree, "memory/a.md"))

    assert_equal 10, sync.first
    id = conflict_id("memory/a.md")

    assert_equal UPDATES, entry_data(id)["kind"]
    id
  end

  # Criterion 6: the version of the hub is no file, and --root deletes the file in the worktree; the
  # deleted version stays in the entry.
  def test_root_deletes_the_file_that_the_hub_deleted
    id = deleted_in_the_hub
    out = manual("memory/a.md")

    assert_includes out, "  hub: missing\n  worktree: #{File.join(manual_dir(id), "worktree.md")}\n  base: none\n  candidate: none\n"
    code, out, err = resolve("memory/a.md", "--root")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--root"), out.lines(chomp: true).first
    refute_path_exists File.join(@tree, "memory/a.md")
    refute_path_exists File.join(@main, "memory/a.md")
    assert_equal "a, worktree\n", File.binread(File.join(files_dir(id), sha("a, worktree\n")))
    assert_equal ["keep\n"] * 2, [read(@main, "memory/keep.md"), read(@tree, "memory/keep.md")]
    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync
  end

  # Criterion 6: --local keeps the file, with its content and its permissions.
  def test_local_keeps_the_file_that_the_hub_deleted
    id = deleted_in_the_hub
    manual("memory/a.md")

    code, out, err = resolve("memory/a.md", "--local")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--local"), out.lines(chomp: true).first
    assert_equal [["a, worktree\n", 0o640]] * 2, [@main, @tree].map { [read(it, "memory/a.md"), mode(it, "memory/a.md")] }
    assert_equal 0, sync.first
  end

  # Without a file in the hub --apply takes the permissions of the worktree.
  def test_apply_takes_the_permissions_of_the_worktree_when_the_hub_has_no_file
    id = deleted_in_the_hub
    manual("memory/a.md")
    merged = merged_file("merged\n")
    File.chmod(0o600, merged)

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal [["merged\n", 0o640]] * 2, [@main, @tree].map { [read(it, "memory/a.md"), mode(it, "memory/a.md")] }
  end

  def test_local_resolves_a_conflict_of_permissions
    synchronized("memory/a.md" => "a\n")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))
    code, out, = sync

    assert_equal 10, code
    assert_includes out, "memory/a.md (#{PROPERTIES})"
    id = conflict_id("memory/a.md")
    manual("memory/a.md")

    code, out, err = resolve("memory/a.md", "--local")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--local"), out.lines(chomp: true).first
    assert_equal [["a\n", 0o640]] * 2, [@main, @tree].map { [read(it, "memory/a.md"), mode(it, "memory/a.md")] }
  end

  def test_local_writes_a_binary_file
    synchronized("memory/a.bin" => "\x00base\xFF\n".b)
    id = conflicting("memory/a.bin", hub: "\x00hub\xFE\n".b, worktree: "\x00worktree\x80\n".b)
    manual("memory/a.bin")

    code, out, err = resolve("memory/a.bin", "--local")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.bin", id, "--local"), out.lines(chomp: true).first
    assert_equal ["\x00worktree\x80\n".b] * 2, [read(@main, "memory/a.bin"), read(@tree, "memory/a.bin")]
  end

  # Points +relative+ of +dir+ to +target+, in place of what was there.
  def link(dir, relative, target)
    full = File.join(dir, relative)
    File.delete(full) if File.symlink?(full)
    File.symlink(target, full)
  end

  # A link in conflict (ICH-744) below memory/: --root writes the link of the hub, and the target of
  # the link it replaced stays in the entry.
  def test_root_writes_a_symbolic_link
    synchronized("memory/keep.md" => "keep\n")
    link(@main, "memory/l", "base")

    assert_equal 0, sync.first
    link(@main, "memory/l", "hub target")
    link(@tree, "memory/l", "worktree target")
    code, out, = sync

    assert_equal 10, code
    assert_includes out, "memory/l (#{LINKS})"
    id = conflict_id("memory/l")

    assert_includes resolve("memory/l")[1], "  hub: symbolic link, sha256 #{sha("hub target")}\n" \
                                            "  worktree: symbolic link, sha256 #{sha("worktree target")}\n"
    assert_includes manual("memory/l"), "  hub: symbolic link to hub target\n  worktree: symbolic link to worktree target\n" \
                                        "  base: none\n  candidate: none\n"
    code, out, err = resolve("memory/l", "--root")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/l", id, "--root"), out.lines(chomp: true).first
    assert_equal ["hub target"] * 2, [@main, @tree].map { File.readlink(File.join(it, "memory/l")) }
    assert_equal "worktree target", File.binread(File.join(files_dir(id), sha("worktree target")))
  end

  # E43a and the decision of the user of 2026-12-18: the delete/modify of a directory has a
  # directory side, which wt resolve does not write.
  def test_a_directory_side_is_refused_and_nothing_is_written
    synchronized("memory/keep.md" => "keep\n", "memory/d/x.md" => "x\n")
    FileUtils.rm_rf(File.join(@main, "memory/d"))
    write_file(@tree, "memory/d/x.md", "x, worktree\n")

    assert_equal 10, sync.first
    id = conflict_id("memory/d")
    worktree = entry_data(id)["snapshots"].last["worktree"]

    assert_includes manual("memory/d"), "  hub: missing\n  worktree: directory, sha256 #{worktree["sha256"]}\n"
    state = frozen(@state)
    untouched = replicas
    message = "wt: memory/d is a directory in the worktree: wt resolve writes files and links only; make the two replicas " \
              "the same by hand, then run 'wt sync'\n"

    [["--root"], ["--local"], ["--apply", merged_file("x\n")]].each do |action|
      assert_equal [20, "", message], resolve("memory/d", *action), action.inspect
    end
    assert_equal state, frozen(@state)
    assert_equal untouched, replicas
  end

  # A directory above the file that one replica lacks gets the permissions of the other replica, so
  # that Unison finds the two equal.
  def test_a_missing_directory_gets_the_permissions_of_the_other_replica
    write_files({"memory/keep.md" => "keep\n", "memory/sub/x.md" => "x\n"}, @main)
    File.chmod(0o750, File.join(@main, "memory/sub"))

    assert_equal 0, sync.first
    assert_equal 0o750, mode(@tree, "memory/sub")
    File.delete(File.join(@main, "memory/sub/x.md"))
    write_file(@tree, "memory/sub/x.md", "x, worktree\n")

    assert_equal 10, sync.first
    id = conflict_id("memory/sub/x.md")
    Dir.rmdir(File.join(@main, "memory/sub"))
    manual("memory/sub/x.md")

    code, out, err = resolve("memory/sub/x.md", "--local")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/sub/x.md", id, "--local"), out.lines(chomp: true).first
    assert_equal [[0o750, "x, worktree\n"]] * 2, [@main, @tree].map { [mode(it, "memory/sub"), read(it, "memory/sub/x.md")] }
  end

  # A directory of the path that became a link to a directory outside the replica: wt never writes
  # through it.
  def test_a_link_above_the_file_is_never_written_through
    synchronized("memory/keep.md" => "keep\n", "memory/sub/x.md" => "x\n", "memory/sub/y.md" => "y\n")
    File.delete(File.join(@main, "memory/sub/x.md"))
    write_file(@tree, "memory/sub/x.md", "x, worktree\n")

    assert_equal 10, sync.first
    conflict_id("memory/sub/x.md")
    outside = File.join(sandbox, "outside")
    Dir.mkdir(outside)
    FileUtils.rm_rf(File.join(@main, "memory/sub"))
    File.symlink(outside, File.join(@main, "memory/sub"))
    manual("memory/sub/x.md")
    untouched = replicas

    [["--local"], ["--apply", merged_file("merged\n")]].each do |action|
      assert_equal [20, "", "wt: #{File.join(@main, "memory/sub")} is not a directory: wt does not write through it\n"],
        resolve("memory/sub/x.md", *action), action.inspect
    end
    assert_empty Dir.children(outside)
    assert_equal untouched, replicas
  end

  # Criterion 11: the resolution reaches another worktree that changed the same file: the entry
  # that was resolved closes, the new conflict is reported, and the code is the one of wt sync --all.
  def test_the_resolution_reaches_another_worktree_that_changed_the_file
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, other)
    id = conflicting("memory/a.md")
    write_file(other, "memory/a.md", "a, other\n")
    manual("memory/a.md")

    code, out, err = resolve("memory/a.md", "--apply", merged_file("merged\n"))

    assert_equal 10, code, out
    assert_includes err, "unresolved conflict"
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    other_id = conflict_id("memory/a.md", other)

    assert_includes out, "[CONFLICT] #{other}: memory/a.md (#{MERGE})\n  id: #{other_id}\n" \
                         "  action: #{command("memory/a.md", "--manual", tree: other)}\n"
    assert_equal "resolved", entry_data(id)["status"]
    assert_equal ["merged\n", "merged\n", "a, other\n"], [@main, @tree, other].map { read(it, "memory/a.md") }
  end

  # A resolution with --apply of memory/a.md, killed right after it wrote the hub: [id, merged file].
  def interrupted
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    merged = merged_file("merged\n")

    assert_nil resolve_with_patch(KILL_AFTER_FIRST_WRITE, "memory/a.md", "--apply", merged).first
    assert_equal ["merged\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_path_exists journal(id)
    assert_equal [0, 1], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY).size }
    [id, merged]
  end

  def repeat(id) = command("memory/a.md", "--apply", File.join(files_dir(id), sha("merged\n")))

  def interruption(id) = "the resolution of memory/a.md in #{@tree} (#{id}) stopped before it finished writing the replicas, and every " \
                         "synchronization waits for it: run '#{repeat(id)}' again"

  # T21 and the decision of the user of 2026-12-18: a resolution killed between its two writes stops
  # every synchronization, of every pair, until the same command completes it.
  def test_t21_an_interrupted_resolution_stops_every_synchronization_until_the_same_command
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, other)
    id, merged = interrupted
    message = "wt: #{interruption(id)}\n"
    write_file(@main, "memory/new.md", "new\n")

    assert_equal [20, message], sync.values_at(0, 2)
    assert_equal [20, message], sync("--dry-run").values_at(0, 2)
    assert_equal [20, message], sync("--all", dir: @main).values_at(0, 2)
    assert_equal [20, message], wt("status", dir: @main).values_at(0, 2)
    assert_equal 20, wt("attach", dir: other).first
    code, out, err = wt("remove", other, dir: @main)

    assert_equal 20, code
    assert_includes out + err, interruption(id)
    assert_path_exists other
    refute_path_exists File.join(other, "memory/new.md")
    assert_equal "memory/a.md, worktree\n", read(@tree, "memory/a.md")
    assert_equal [0, "[INTERRUPTED] #{@tree}: memory/a.md (#{MERGE})\n  id: #{id}\n  action: #{repeat(id)}\n", ""], resolve("memory/a.md")
    document = JSON.parse(resolve("memory/a.md", "--json")[1])

    assert_equal [true, repeat(id), [repeat(id)]], document.values_at("ok", "interrupted", "actions")
    assert_equal [20, "", message], resolve("memory/a.md", "--manual")

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["merged\n"] * 3, [@main, @tree, other].map { read(it, "memory/a.md") }
    assert_equal "new\n", read(other, "memory/new.md")
    assert_equal "resolved", entry_data(id)["status"]
    refute_path_exists journal(id)
    assert_equal [[], []], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY) }
    assert_equal [0, ""], sync.values_at(0, 2)
  end

  # Criterion 11: the output says when the synchronization after the writes leaves the entry open:
  # here the worktree changes again between the writes and the synchronization.
  def test_the_output_says_when_the_entry_stays_open
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")

    code, out, = resolve_with_patch(<<~RUBY, "memory/a.md", "--apply", merged_file("merged\n"))
      Wt::Resolve.prepend(Module.new do
        private def finish(entry)
          File.write(File.join(@pair.worktree, entry.path), "changed before the synchronization\n")
          super
        end
      end)
    RUBY

    assert_equal 10, code, out
    assert_equal "[OPEN] #{@tree}: memory/a.md (#{id}): written with --apply; the conflict is still open", out.lines(chomp: true).first
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (#{MERGE})\n  id: #{id}\n"
    assert_equal "open", entry_data(id)["status"]
  end

  # A replica that changes between the two renames: the first write stays, and the journal with it
  # (decision of the user of 2026-12-18: a refusal after the first rename is an interruption).
  def test_a_replica_changed_between_the_two_writes_is_an_interruption
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")

    code, out, err = resolve_with_patch(<<~RUBY, "memory/a.md", "--apply", merged_file("merged\n"))
      Wt::Resolve.prepend(Module.new do
        private def replace(entry, journal, side)
          super
          File.write(File.join(@pair.worktree, entry.path), "changed between the writes\n") if side == "hub"
        end
      end)
    RUBY

    assert_equal [20, "", "wt: a replica changed while wt wrote it; #{interruption(id)}\n"], [code, out, err]
    assert_equal ["merged\n", "changed between the writes\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    # The temporary file of the worktree stays, named in the journal: the same command removes it.
    assert_equal [[], [JSON.parse(File.read(journal(id))).dig("sides", "worktree", "temporary")]],
      [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY) }
  end

  # Criterion 9: only the same command completes the resolution; the copy that the message names is
  # the same command.
  def test_t21_another_command_after_the_interruption_is_refused
    synchronized("memory/a.md" => "a\n")
    id, = interrupted
    untouched = replicas

    [["--root"], ["--local"], ["--apply", merged_file("other\n", "other.md")]].each do |action|
      assert_equal [20, "", "wt: #{interruption(id)}\n"], resolve("memory/a.md", *action), action.inspect
    end
    assert_equal untouched, replicas
    assert_path_exists journal(id)

    code, out, err = resolve("memory/a.md", "--apply", File.join(files_dir(id), sha("merged\n")))

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["merged\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # Criterion 9: a replica that is neither the version before nor the one after is kept in the
  # entry and left as it is, with the journal; once put back, the same command completes.
  def test_t21_a_replica_in_a_third_state_is_kept_and_left_as_it_is
    synchronized("memory/a.md" => "a\n")
    id, merged = interrupted
    write_file(@tree, "memory/a.md", "third\n")
    before = File.read(journal(id))
    files = files_dir(id)

    assert_equal [20, "", "wt: #{File.join(@tree, "memory/a.md")} is neither the version before the resolution nor the one after " \
                          "it (wt kept it in #{File.join(files, sha("third\n"))}): put back " \
                          "#{File.join(files, sha("memory/a.md, worktree\n"))} or #{File.join(files, sha("merged\n"))} by hand, " \
                          "then run '#{repeat(id)}' again\n"], resolve("memory/a.md", "--apply", merged)
    assert_equal "third\n", File.binread(File.join(files, sha("third\n")))
    assert_equal before, File.read(journal(id))
    assert_equal ["merged\n", "third\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal 20, sync.first

    write_file(@tree, "memory/a.md", "memory/a.md, worktree\n")
    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["merged\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # A journal whose sides are all still the version before: nothing was written, and the same
  # command takes back the temporary files and starts again.
  def test_t21_an_interruption_before_the_first_write_starts_again
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    merged = merged_file("merged\n")

    assert_nil resolve_with_patch(KILL_BEFORE_FIRST_WRITE, "memory/a.md", "--apply", merged).first
    data = JSON.parse(File.read(journal(id)))

    assert_equal ["apply", sha("merged\n")], [data["action"], data.dig("target", "sha256")]
    assert_equal [sha("memory/a.md, hub\n"), sha("memory/a.md, worktree\n")], %w[hub worktree].map { data.dig("sides", it, "before", "sha256") }
    assert_equal ["memory/a.md, hub\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal [1, 1], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY).size }

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["merged\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal [[], []], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY) }
    refute_path_exists journal(id)
    assert_equal 0, sync.first
  end

  # Finding #1 of the review of PR #12: a second interruption, during the recovery and before the
  # rename in the worktree, keeps the plan of the journal; the same command then completes it.
  def test_t21_a_second_interruption_during_the_recovery_keeps_the_journal
    synchronized("memory/a.md" => "a\n")
    id, merged = interrupted

    assert_nil resolve_with_patch(KILL_BEFORE_FIRST_WRITE, "memory/a.md", "--apply", merged).first
    assert_equal ["merged\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_path_exists journal(id)
    assert_equal [20, "wt: #{interruption(id)}\n"], sync.values_at(0, 2)

    code, out, err = resolve("memory/a.md", "--apply", merged)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_equal ["merged\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal [[], []], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY) }
    refute_path_exists journal(id)
  end

  # Finding #10 of the review of PR #12: what the synchronization of the pair did (a leftover moved
  # out of the hub) stays in the output, before the synchronization of every pair.
  def test_the_output_keeps_both_synchronizations
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    write_file(@main, "memory/.unison.merge1-b.md", "left\n")

    code, out, err = resolve("memory/a.md", "--apply", merged_file("merged\n"))

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
    assert_includes out, "[LEFTOVER] #{@main}: memory/.unison.merge1-b.md moved to "
    refute_path_exists File.join(@main, "memory/.unison.merge1-b.md")
  end

  # Finding #5 of the targeted review of PR #12: two synchronizations that fail with the same code
  # and different causes both reach the output, in text and in JSON, after the line of the entry.
  def test_the_output_keeps_the_errors_of_both_synchronizations
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")
    patch = "Wt::Sync.prepend(Module.new { def run_locked(*) = raise(Wt::Error, @all ? \"all pairs failed\" : \"the pair failed\") })\n"

    code, out, err = resolve_with_patch(patch, "memory/a.md", "--apply", merged_file("merged\n"))

    assert_equal 20, code
    assert_equal "[OPEN] #{@tree}: memory/a.md (#{id}): written with --apply; the conflict is still open", out.lines(chomp: true).first
    assert_equal "wt: the pair failed; all pairs failed\n", err
    conflicting("memory/b.md")
    manual("memory/b.md")

    code, out, = resolve_with_patch(patch, "memory/b.md", "--apply", merged_file("merged\n"), "--json")

    assert_equal [20, false, "the pair failed; all pairs failed", []], [code, *JSON.parse(out).values_at("ok", "message", "syncs")]
  end

  # Finding #1 of the review of f3f7f9f: another conflict of the pair stays open, and both
  # synchronizations exit with 10. The cause of a conflict is printed once.
  def test_the_output_names_a_conflict_that_stays_once
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    id = conflicting("memory/a.md")
    write_file(@main, "memory/b.md", "b, hub\n")
    write_file(@tree, "memory/b.md", "b, worktree\n")

    assert_equal 10, sync.first
    manual("memory/a.md")

    code, out, err = resolve("memory/a.md", "--apply", merged_file("merged\n"))

    assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err]
    assert_equal resolved_line("memory/a.md", id, "--apply"), out.lines(chomp: true).first
  end

  # Finding #4 of the review of PR #12: a side already written that changes while the recovery
  # prepares the other one stops the recovery; the journal stays and nothing more is written.
  def test_t21_a_written_side_changed_during_the_recovery_keeps_the_journal
    synchronized("memory/a.md" => "a\n")
    id, merged = interrupted
    hub = File.join(@main, "memory/a.md")
    patch = "Wt::Resolve.prepend(Module.new { private def prepare(*) = File.write(#{hub.inspect}, \"edited\\n\").then { super } })\n"

    code, out, err = resolve_with_patch(patch, "memory/a.md", "--apply", merged)

    assert_equal 20, code, out
    assert_includes err, "a replica changed while wt wrote it; #{interruption(id)}"
    assert_equal ["edited\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_path_exists journal(id)
    assert_equal [], Dir.children(File.join(@tree, "memory")).grep(TEMPORARY)
  end

  # Finding #1 of the targeted review of PR #12: the side already written changes after the check
  # that follows the preparation, while wt reads the other side again. The journal stays, the
  # command exits with 20 and no synchronization runs.
  def test_t21_a_written_side_changed_while_the_recovery_writes_keeps_the_journal
    synchronized("memory/a.md" => "a\n")
    id, merged = interrupted
    hub = File.join(@main, "memory/a.md")
    patch = "Wt::Resolve.prepend(Module.new { private def replace(*) = File.write(#{hub.inspect}, \"edited\\n\").then { super } })\n"

    code, out, err = resolve_with_patch(patch, "memory/a.md", "--apply", merged)

    assert_equal [20, ""], [code, out]
    assert_includes err, "a replica changed while wt wrote it; #{interruption(id)}"
    assert_equal ["edited\n", "merged\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_path_exists journal(id)
    assert_equal "open", entry_data(id)["status"]
    code, _, err = resolve("memory/a.md", "--apply", merged)

    assert_equal 20, code
    assert_includes err, "is neither the version before the resolution nor the one after it (wt kept it in "
    assert_path_exists journal(id)
  end

  # Finding #2 of the review of f3f7f9f: the first attempt checks the hub again after the last
  # rename, when it wrote the hub (--apply) and when it did not (--root). A hub saved while wt read
  # the worktree keeps the journal: 20, then the third state of A7.
  def test_t21_a_side_changed_while_the_first_attempt_writes_keeps_the_journal
    [[["--apply", merged_file("merged\n")], "merged\n"], [["--root"], "memory/a.md, hub\n"]].each do |action, written|
      synchronized("memory/a.md" => "a\n")
      id = conflicting("memory/a.md")
      manual("memory/a.md")
      hub = File.join(@main, "memory/a.md")
      patch = "Wt::Resolve.prepend(Module.new { private def replace(entry, journal, side) = " \
              "(File.write(#{hub.inspect}, \"edited\\n\") if side == \"worktree\").then { super } })\n"

      code, out, err = resolve_with_patch(patch, "memory/a.md", *action)

      assert_equal [20, ""], [code, out], action.inspect
      assert_includes err, "a replica changed while wt wrote it"
      assert_equal ["edited\n", written], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
      assert_path_exists journal(id)
      code, _, err = resolve("memory/a.md", *action)

      assert_equal 20, code
      assert_includes err, "is neither the version before the resolution nor the one after it"
      File.delete(journal(id))
      write_files({"memory/a.md" => "a\n"}, @main, @tree)
    end
  end

  # Finding #6 of the targeted review of PR #12: a directory that the first attempt created stays in
  # the journal across recoveries; when every replica is the version before again (A8), it goes
  # with the journal, also when the command then refuses to write.
  def test_t21_a_directory_created_before_two_interruptions_goes_with_the_journal
    synchronized("memory/keep.md" => "keep\n", "memory/sub/x.md" => "x\n")
    write_file(@main, "memory/sub/x.md", "x, hub\n")
    File.delete(File.join(@tree, "memory/sub/x.md"))

    assert_equal 10, sync.first
    id = conflict_id("memory/sub/x.md")
    Dir.rmdir(File.join(@tree, "memory/sub"))
    manual("memory/sub/x.md")
    merged = merged_file("merged\n")

    assert_nil resolve_with_patch(KILL_AFTER_FIRST_WRITE, "memory/sub/x.md", "--apply", merged).first
    assert_nil resolve_with_patch(KILL_BEFORE_FIRST_WRITE, "memory/sub/x.md", "--apply", merged).first
    assert_equal "merged\n", read(@main, "memory/sub/x.md")
    refute_path_exists File.join(@tree, "memory/sub/x.md")
    write_file(@main, "memory/sub/x.md", "x, hub\n")
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md]\n")

    assert_equal 20, resolve("memory/sub/x.md", "--apply", merged).first
    refute_path_exists journal(id)
    refute_path_exists File.join(@tree, "memory/sub")
  end

  # Finding #6 of the review of PR #12 (A6): a recovery does not write a path that is no longer
  # shared either; the journal stays until the path comes back.
  def test_t21_the_recovery_does_not_write_a_path_that_is_no_longer_shared
    synchronized("memory/a.md" => "a\n")
    id, merged = interrupted
    config = File.join(@state, "config.yml")
    File.write(config, "version: 1\npaths: [CLAUDE.md, handoff.md]\n")

    assert_equal [20, "", "wt: memory/a.md is no longer a shared path in #{config}: wt does not write it\n"],
      resolve("memory/a.md", "--apply", merged)
    assert_equal ["merged\n", "memory/a.md, worktree\n"], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_path_exists journal(id)
    File.write(config, "version: 1\npaths: [CLAUDE.md, handoff.md, memory]\n")

    assert_equal 0, resolve("memory/a.md", "--apply", merged).first
    assert_equal ["merged\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end

  # Finding #7 of the review of PR #12 (A8): a journal with nothing written does not hold the
  # command: another action runs anew.
  def test_t21_another_action_after_an_interruption_before_the_first_write
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    manual("memory/a.md")

    assert_nil resolve_with_patch(KILL_BEFORE_FIRST_WRITE, "memory/a.md", "--root").first
    assert_path_exists journal(id)

    code, out, err = resolve("memory/a.md", "--local")

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("memory/a.md", id, "--local"), out.lines(chomp: true).first
    assert_equal ["memory/a.md, worktree\n"] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal [[], []], [@main, @tree].map { Dir.children(File.join(it, "memory")).grep(TEMPORARY) }
    refute_path_exists journal(id)
  end

  # The decision of the user of 2026-12-18 (A9): a journal of a pair without a usable worktree stops
  # nothing, since nothing could complete it.
  def test_t21_the_journal_of_a_pair_without_a_usable_worktree_stops_nothing
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, other)
    id, = interrupted
    git(@main, "worktree", "remove", "--force", @tree)
    write_file(@main, "memory/new.md", "new\n")

    code, out, err = sync("--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal ["merged\n", "new\n"], [read(other, "memory/a.md"), read(other, "memory/new.md")]
    assert_path_exists journal(id)
  end

  # Before any write (decisions of the user of 2026-12-18): a path that is no longer shared, another
  # resolution that stopped, the checks of wt sync and a pair that needs recovery stop the action.
  def test_an_action_stops_before_any_write
    synchronized("handoff.md" => "next\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n")
    conflicting("handoff.md")
    conflicting("memory/b.md")
    %w[handoff.md memory/b.md].each { manual(it) }
    untouched = replicas
    config = File.join(@state, "config.yml")
    shared = File.read(config)
    File.write(config, "version: 1\npaths: [CLAUDE.md, memory]\n")

    assert_equal [20, "", "wt: handoff.md is no longer a shared path in #{config}: wt does not write it\n"], resolve("handoff.md", "--root")
    assert_equal ["handoff.md, hub\n", "handoff.md, worktree\n"], [read(@main, "handoff.md"), read(@tree, "handoff.md")]
    assert_equal untouched, replicas
    File.write(config, shared)
    git(@tree, "init", "-q", "memory/tool")

    assert_equal [20, "", "wt: #{@tree}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it\n"],
      resolve("memory/b.md", "--root")
    assert_equal ["memory/b.md, hub\n", "memory/b.md, worktree\n"], [read(@main, "memory/b.md"), read(@tree, "memory/b.md")]
    FileUtils.rm_rf(File.join(@tree, "memory/tool"))
    archives = File.join(@state, "pairs", pair_id)
    Dir.children(archives).grep(/\Aar\h{32}\z/).each { File.delete(File.join(archives, it)) }
    untouched = replicas

    assert_equal [20, "", "wt: the archives of the pair of #{@tree} need recovery: run 'wt attach #{Shellwords.escape(@tree)}', " \
                          "then resolve the conflict\n"], resolve("memory/b.md", "--local")
    assert_equal untouched, replicas
  end

  # Criterion 9 and the decision of the user of 2026-12-18: an interrupted resolution stops the
  # actions on the other conflicts too.
  def test_an_interrupted_resolution_stops_the_actions_on_another_conflict
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    conflicting("memory/b.md")
    id, = interrupted
    manual("memory/b.md")

    assert_equal [20, "", "wt: #{interruption(id)}\n"], resolve("memory/b.md", "--root")
    assert_equal ["memory/b.md, hub\n", "memory/b.md, worktree\n"], [read(@main, "memory/b.md"), read(@tree, "memory/b.md")]
  end

  # The forms that only read take no lock; the others wait for it, like wt sync.
  def test_only_the_forms_that_write_take_the_lock
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n")

    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      assert_includes resolve("memory/a.md")[1], "  id: #{id}\n"
      [["--manual"], ["--root"]].each do |action|
        code, out, err = resolve("memory/a.md", *action)

        assert_equal [11, ""], [code, out], action.inspect
        assert_includes err, "another wt process holds the lock"
      end
    end
    assert_nil entry_data(id)["analyzed"]
  end

  # Criterion 14: one JSON document for every form, and for an error before the report.
  def test_json_for_every_form
    synchronized("memory/a.md" => "a\n")
    id = conflicting("memory/a.md")
    data = entry_data(id)
    conflict = {"id" => id, "pair" => pair_id, "worktree" => @tree, "path" => "memory/a.md", "kind" => MERGE,
                "opened" => data["opened"], "status" => "open", "snapshots" => 1, "analyzed" => nil, "snapshot" => data["snapshots"].last}
    every = actions("memory/a.md").map { it.delete_prefix("  action: ") }

    code, out, err = resolve("memory/a.md", "--json")

    assert_equal [0, "", 1], [code, err, out.lines.size]
    assert_equal({"ok" => true, "code" => 0, "message" => nil, "action" => nil, "conflict" => conflict, "interrupted" => nil,
                  "copies" => {}, "links" => {}, "notes" => [], "actions" => every, "closed" => nil, "syncs" => []}, JSON.parse(out))

    code, out, err = resolve("memory/a.md", "--root", "--json")
    document = JSON.parse(out)

    assert_equal [10, ""], [code, err]
    assert_equal [false, 10, "root", nil, []], document.values_at("ok", "code", "action", "closed", "syncs")
    assert_includes document["message"], "an action writes only the versions that 'wt resolve --manual' showed last"

    code, out, err = resolve("memory/a.md", "--manual", "--json")
    document = JSON.parse(out)
    folder = manual_dir(id)

    assert_equal [0, ""], [code, err]
    assert_equal ["manual", %w[hub worktree base candidate].to_h { [it, File.join(folder, "#{it}.md")] }, every.drop(1), 0],
      [document["action"], document["copies"], document["actions"], document.dig("conflict", "analyzed")]

    code, out, err = resolve("memory/a.md", "--apply", merged_file("merged\n"), "--json")
    document = JSON.parse(out)

    assert_equal [0, ""], [code, err]
    assert_equal [true, "apply", true, "resolved", [], nil],
      [*document.values_at("ok", "action", "closed"), document.dig("conflict", "status"), *document.values_at("actions", "message")]
    assert_equal [[true, false, nil], [true, true, true]], document["syncs"].map { it.values_at("ok", "all", "converged") }

    assert_equal [20, {"ok" => false, "code" => 20, "message" => "the conflict of memory/a.md in #{@tree} is already resolved"}, ""],
      resolve("memory/a.md", "--json").then { [it[0], JSON.parse(it[1]), it[2]] }
  end

  # Criterion 13: never interactive; the actions exclude each other.
  def test_usage_errors
    [%w[], %w[memory/a.md memory/b.md], %w[memory/a.md --root --local], %w[memory/a.md --manual --apply x],
      %w[memory/a.md --apply], %w[memory/a.md --quiet], %w[memory/a.md --all], %w[memory/a.md --root --json --local]].each do |args|
      code, out, err = resolve(*args)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, "#{USAGE}\n", args.inspect
      refute_match BACKTRACE, err
    end
    assert_equal "wt: --root and --local cannot be used together\n", resolve("memory/a.md", "--root", "--local")[2].lines.first
    assert_equal "wt: missing <file>\n", resolve[2].lines.first
  end

  # Criterion 15.
  def test_help_lists_and_shows_resolve
    _, out, = wt("help", dir: @main)

    assert_match(/^  resolve <file> \[--worktree <path>\] \[--manual \| --apply <merged-file> \| --root \| --local\] \[--json\] +Show a conflict, prepare its versions or write one version in both replicas$/, out)
    code, out, err = wt("help", "resolve", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "#{USAGE}\n"
    %w[--worktree --manual --apply --root --local --json].each { assert_includes out, it }
    assert_includes out, "A resolution that stopped after one write stops every synchronization until the same command runs again."
    assert_equal [0, out, ""], resolve("--help")
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")
    linked = add_worktree(main, File.join(sandbox, "plain-tree"), "--detach")

    [[], ["--manual"], ["--root"]].each do |action|
      assert_equal [20, "", "wt: #{NOT_INITIALIZED}\n"], resolve("memory/a.md", *action, dir: linked), action.inspect
    end
    assert_equal({"ok" => false, "code" => 20, "message" => NOT_INITIALIZED}, JSON.parse(resolve("memory/a.md", "--json", dir: main)[1]))
    refute_path_exists File.join(main, ".git", "unison")
  end

  # A file name that is not UTF-8: the action line quotes it by bytes, the JSON has U+FFFD, and the
  # resolution writes it.
  # Finding #8 of the review of PR #12: the command of the action line works for a path that begins
  # with "-": the options come first, then "--" and the path. Run as a shell reads it.
  def test_the_action_line_of_a_path_that_begins_with_a_dash
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md, memory, -note.md]\n")
    synchronized("-note.md" => "a\n")
    id = conflicting("-note.md")
    _, out, = sync
    action = out[/^  action: (.*)$/, 1]

    assert_equal "wt resolve --worktree #{Shellwords.escape(@tree)} --manual -- -note.md", action
    _, json, = sync("--json")

    assert_equal action, JSON.parse(json).dig("pairs", 0, "conflicts", 0, "action")
    code, out, err = wt(*Shellwords.split(action).drop(1), dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out, "  action: wt resolve --worktree #{Shellwords.escape(@tree)} --apply <merged-file> -- -note.md\n"
    code, out, err = wt(*Shellwords.split("wt resolve --worktree #{Shellwords.escape(@tree)} --root -- -note.md").drop(1), dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line("-note.md", id, "--root"), out.lines(chomp: true).first
  end

  def test_a_file_name_that_is_not_utf8
    name = "memory/caf\xE9.md"
    synchronized(name => "a\n")
    id = conflicting(name, hub: "hub\n", worktree: "worktree\n")
    manual = "wt resolve memory/caf\\\xE9.md --worktree #{Shellwords.escape(@tree)} --manual"
    _, out, = sync

    assert_includes out.b, "  id: #{id}\n  action: #{manual}\n".b
    out = manual(name)

    assert_includes out.b, "[CONFLICT] #{@tree}: #{name} (#{MERGE})\n  id: #{id}\n".b
    assert_includes out.b, "  hub: #{File.join(manual_dir(id), "hub.md")}\n".b
    document = JSON.parse(resolve(name, "--json")[1])

    assert_equal ["memory/caf\uFFFD.md", manual.dup.force_encoding(Encoding::UTF_8).scrub],
      [document.dig("conflict", "path"), document["actions"].first]

    code, out, err = resolve(name, "--apply", merged_file("merged\n"))

    assert_equal [0, ""], [code, err], out
    assert_equal resolved_line(name, id, "--apply").b, out.b.lines.first.chomp
    assert_equal ["merged\n"] * 2, [read(@main, name), read(@tree, name)]
  end

  # Git sets GIT_DIR for a hook, an alias and `git rebase --exec`: the pair stays the one of the
  # current directory.
  def test_inherited_git_variables_do_not_change_the_pair
    other = tree("other")
    synchronized("memory/a.md" => "a\n")
    synchronized({}, other)
    id = conflicting("memory/a.md")
    other_id = conflicting("memory/a.md", other)
    env = {"GIT_DIR" => git(other, "rev-parse", "--absolute-git-dir").chomp, "GIT_WORK_TREE" => other}

    assert_includes resolve("memory/a.md", env:)[1], "  id: #{id}\n"
    manual("memory/a.md", env:)

    assert_equal [0, nil], [entry_data(id)["analyzed"], entry_data(other_id)["analyzed"]]
    code, out, = resolve("memory/a.md", "--root", env:)

    # The conflict of the other pair stays: the synchronization of every pair exits with 10.
    assert_equal 10, code
    assert_equal resolved_line("memory/a.md", id, "--root"), out.lines(chomp: true).first
    assert_equal ["resolved", "open"], [entry_data(id)["status"], entry_data(other_id)["status"]]
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»; WtCommand starts wt with LC_ALL=C): a linked
  # worktree with a conflict gets the copies and the resolution; elsewhere one line and 20.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_resolve_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      @state = File.join(hostile.main, ".git", "unison")
      linked = hostile.dir != hostile.main && !hostile.refusal && !hostile.unison_refusal
      if linked
        write_file(hostile.main, "memory/a.md", "a\n")
        assert_equal 0, wt("sync", dir: hostile.dir).first
        write_file(hostile.main, "memory/a.md", "hub\n")
        write_file(hostile.dir, "memory/a.md", "worktree\n")
        assert_equal 10, wt("sync", dir: hostile.dir).first
      end

      code, out, err = wt_in(hostile, "resolve", "memory/a.md", "--manual")

      refute_match BACKTRACE, err
      unless linked
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal || "no open conflict for memory/a.md")}/, err)
        next
      end

      id = conflict_id("memory/a.md")

      assert_equal [0, ""], [code, err]
      assert_includes out.b, "  hub: #{File.join(@state, "conflicts", id, "manual", "hub.md")}\n".b
      code, out, err = wt_in(hostile, "resolve", "memory/a.md", "--apply", merged_file("merged\n"))

      assert_equal [0, ""], [code, err], out
      assert out.b.start_with?("[RESOLVED] #{hostile.dir}: memory/a.md (#{id}): written with --apply; the conflict is closed\n".b), out
      [hostile.main, hostile.dir].each { assert_equal "merged\n", File.read(File.join(it, "memory/a.md")), it }
    end
  end
end
