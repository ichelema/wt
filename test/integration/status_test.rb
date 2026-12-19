# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require "yaml"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"
require_relative "../support/conflict_entries"

# `wt status`: the last result of every pair and the simulation of `wt sync --all --dry-run` on a
# copy of the archives (WT_PLAN.md, sections 3 and 14, E34), with real Git worktrees and the real Unison.
class StatusTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths
  include ConflictEntries

  SHARED = %w[CLAUDE.md handoff.md memory].freeze
  ARCHIVE = /\Aar\h{32}\z/
  BACKTRACE = /\.rb:\d+:in /
  USAGE = "Usage: wt status [--worktree <path>] [--json] [--quiet]"
  OPTIONS = %w[--worktree --json --quiet].freeze
  CONFLICT = "unresolved conflict: the conflicting paths were left as they are"
  LAST_CONFLICT = "the last synchronization of a pair ended with a conflict"
  UNREGISTERED = "a worktree with its own shared files is not registered: run 'wt attach' for it"
  RECOVERY = "the Unison archives changed or disappeared since the last synchronization; recovery needed, " \
             "nothing was synchronized; 'wt attach %s' starts a new base: a union, where a file deleted since the " \
             "last synchronization comes back and a file changed on one side only becomes a conflict"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def status(*args, dir: @main, env: {}) = wt("status", *args, dir:, env:)

  # Linked worktrees outside the hub, in the order of `git worktree list`.
  def trees(*names)
    created = names.map { add_worktree(@main, File.join(sandbox, it), "--detach") }
    linked & created
  end

  def linked = Wt::Repository.discover(@main).linked_worktrees.map(&:path)

  def marker(tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree) = File.read(marker(tree)).chomp

  def pair_dir(tree) = File.join(@state, "pairs", pair_id(tree))

  def registry_path = File.join(@state, "state", "pairs.json")

  def results_path = File.join(@state, "state", "results.json")

  def registry = File.exist?(registry_path) ? JSON.parse(File.read(registry_path))["pairs"] : []

  def results = JSON.parse(File.read(results_path))["pairs"]

  def tmp = File.join(@state, "tmp")

  # The [LAST] line of the pair of +tree+, with the time that results.json holds.
  def last_line(tree, outcome) = "[LAST] #{tree}: #{results.fetch(pair_id(tree))["time"]} #{outcome}"

  def configure(**settings)
    config = {"version" => 1, "paths" => Wt::Config::DEFAULT_PATHS}.merge(settings.transform_keys(&:to_s))
    File.write(File.join(@state, "config.yml"), YAML.dump(config))
  end

  # Writes +files+ ({ relative => content }) in every directory of +dirs+.
  def write_files(files, *dirs)
    dirs.each { |dir| files.each { |relative, content| write_file(dir, relative, content) } }
  end

  # The hub holds +files+ and `wt sync --all` registers every linked worktree, which ends with them.
  def synchronized(files = {"memory/a.md" => "a\n"})
    write_files(files, @main)
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
  end

  # Type, mode, modification time and content of every shared entry of +dir+, directories included.
  def shared(dir)
    SHARED.each_with_object({}) do |path, entries|
      full = File.join(dir, path)
      next unless File.symlink?(full) || File.exist?(full)

      stat = File.lstat(full)
      entries[path] = [stat.ftype, stat.mode, stat.mtime, (Digest::SHA256.file(full).hexdigest if stat.file?)]
      snapshot(full).each { |entry, value| entries["#{path}/#{entry}"] = value } if stat.directory?
    end
  end

  # Every entry under .git/unison: a simulation creates and removes tmp/, which changes only the
  # time of .git/unison itself (decision of the user of 2026-12-13).
  def state = snapshot(@state).except(".")

  # The shared files of +dir+ by relative path: their content, or :directory.
  def contents(dir)
    entries = Dir.glob(SHARED.flat_map { [it, "#{it}/**/*"] }, File::FNM_DOTMATCH, base: dir).reject { it.end_with?("/.") }
    entries.uniq.sort.to_h do |entry|
      path = File.join(dir, entry)
      [entry, File.directory?(path) ? :directory : File.read(path)]
    end
  end

  # The paths of the [PENDING] lines that name a change, without the worktree.
  def pending_paths(out)
    out.lines(chomp: true).filter_map { it[/\A\[PENDING\] .+?: (?:create|update|delete) (.+)\z/, 1] }
  end

  # T22: everything that the next `wt sync --all` would see, and the state of wt.
  def test_t22_status_twice_changes_nothing_and_sync_all_propagates_what_it_listed
    first, second = trees("first", "second")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n", "memory/c.md" => "c\n", "memory/keep.md" => "keep\n",
      "CLAUDE.md" => "rules\n")
    third = trees("third").first
    write_file(third, "memory/mine.md", "mine\n")
    write_file(@main, "memory/h.md", "h\n")
    write_file(first, "memory/b.md", "b, first\n")
    File.delete(File.join(first, "memory/c.md"))
    write_file(@main, "memory/a.md", "a, hub\n")
    File.delete(File.join(second, "memory/a.md"))
    # The same line changed on both sides: the simulation shows a merge, which wt sync finds in conflict.
    write_file(@main, "memory/keep.md", "keep, hub\n")
    write_file(second, "memory/keep.md", "keep, second\n")
    replicas = [@main, first, second, third]
    unchanged = -> { [replicas.map { shared(it) }, state, replicas.map { git(it, "status", "--porcelain") }] }
    before = unchanged.call

    runs = Array.new(2) { status }

    runs.each do |code, out, err|
      assert_equal [10, "wt: #{CONFLICT}\n"], [code, err], out
      assert_equal runs.first[1], out
    end
    out = runs.first[1]

    assert_includes out, "[CONFLICT] #{second}: memory/a.md (conflicting updates)\n"
    assert_includes out, "[PENDING] #{second}: merge memory/keep.md\n"
    assert_includes out, "[UNREGISTERED] #{third}: its shared files differ from the hub: memory/mine.md\n"
    assert_equal ["create memory/h.md", "delete memory/c.md", "update memory/a.md", "update memory/b.md", "update memory/keep.md"],
      out.lines(chomp: true).grep(/\A\[PENDING\] #{Regexp.escape(first)}: /).map { it.split(": ", 2).last }.sort
    assert_equal before, unchanged.call
    refute_path_exists tmp

    contents_before = replicas.to_h { [it, contents(it)] }
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 10, code, out
    changed = replicas.flat_map do |dir|
      after = contents(dir)
      (contents_before[dir].keys | after.keys).reject { contents_before[dir][it] == after[it] }
    end

    assert_equal pending_paths(runs.first[1]).uniq.sort, changed.uniq.sort
    assert_equal "a, hub\n", File.read(File.join(@main, "memory/a.md"))
    refute_path_exists File.join(second, "memory/a.md")
    assert_equal ["keep, hub\n", "keep, second\n"], [@main, second].map { File.read(File.join(it, "memory/keep.md")) }
    assert_equal contents_before[third], contents(third)
  end

  def test_a_clean_state_after_sync_all_exits_with_0
    first, second = trees("first", "second")
    synchronized

    code, out, err = status

    assert_equal [0, ""], [code, err]
    assert_equal [first, second].flat_map { [last_line(it, "ok"), "[OK] #{it}: nothing to synchronize"] },
      out.lines(chomp: true)
    assert_match(/\A\[LAST\] \S+: \d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ ok\z/, out.lines(chomp: true).first)
  end

  def test_a_conflict_known_only_from_the_last_result_exits_with_10
    tree = trees("tree").first
    synchronized
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(tree, "memory/a.md", "a, worktree\n")

    assert_equal 10, wt("sync", dir: tree).first
    write_file(tree, "memory/a.md", "a, hub\n")

    code, out, err = status

    assert_equal [10, "wt: #{LAST_CONFLICT}\n"], [code, err]
    assert_equal [last_line(tree, "conflict"), "[LAST CONFLICT] #{tree}: memory/a.md (merge conflict)",
      "[OK] #{tree}: nothing to synchronize"], out.lines(chomp: true)
  end

  def test_a_conflict_found_only_by_the_simulation_exits_with_10
    tree = trees("tree").first
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    # A delete/modify: with auto_merge_text a change of contents on both sides is a merge, not a conflict.
    write_file(@main, "memory/a.md", "a, hub\n")
    File.delete(File.join(tree, "memory/a.md"))
    write_file(tree, "memory/b.md", "b, worktree\n")

    code, out, err = status

    assert_equal [10, "wt: #{CONFLICT}\n"], [code, err]
    assert_equal [last_line(tree, "ok"), "[CONFLICT] #{tree}: memory/a.md (conflicting updates)",
      "[PENDING] #{tree}: update memory/b.md"], out.lines(chomp: true)
  end

  # With auto_merge_text a regular file changed on both sides is a merge that wt sync will try: the
  # simulation never runs the merge helper, so it cannot tell a clean merge from a conflict, and
  # shows a merge also when the same line changed (decision of the user of 2026-12-15).
  def test_a_file_changed_on_both_sides_is_a_pending_merge
    tree = trees("tree").first
    configure(auto_merge_text: true)
    lines = %w[one two three four five].map { "#{it}\n" }
    synchronized("memory/a.md" => lines.join)
    write_file(@main, "memory/a.md", ["one, hub\n", *lines.drop(1)].join)
    write_file(tree, "memory/a.md", [*lines.take(4), "five, worktree\n"].join)
    simulated = lambda do
      code, out, err = status

      assert_equal [0, ""], [code, err]
      assert_equal [last_line(tree, "ok"), "[PENDING] #{tree}: merge memory/a.md"], out.lines(chomp: true)
      assert_equal [0, "[PENDING] #{tree}: merge memory/a.md\n", ""], wt("sync", "--dry-run", dir: tree)
      assert_empty Dir.glob(File.join(@state, "pairs", "*", "merge-*"))
      assert_empty Dir.children(conflicts_dir)
    end

    simulated.call
    code, out, err = wt("sync", dir: tree)

    assert_equal [0, ""], [code, err], out
    merged = ["one, hub\n", *lines[1, 3], "five, worktree\n"].join

    assert_equal [merged, merged], [@main, tree].map { File.read(File.join(it, "memory/a.md")) }
    assert_empty Dir.children(conflicts_dir)

    write_file(@main, "memory/a.md", "one, hub again\n")
    write_file(tree, "memory/a.md", "one, worktree again\n")
    simulated.call
    code, out, err = wt("sync", dir: tree)

    assert_equal [10, "wt: #{CONFLICT}\n"], [code, err]
    assert_equal ["[CONFLICT] #{tree}: memory/a.md (merge conflict)", "  id: #{conflict_id("memory/a.md")}",
      "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(tree)} --manual", "[PARTIAL] #{tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    assert_equal ["one, hub again\n", "one, worktree again\n"], [@main, tree].map { File.read(File.join(it, "memory/a.md")) }
  end

  # T19: archives changed by hand stop the pair before Unison, in the simulation too.
  def test_archives_changed_by_hand_are_an_error_of_the_pair_and_stay_as_they_are
    first, second = trees("first", "second")
    synchronized
    id = pair_id(first)
    archive = Dir.children(pair_dir(first)).grep(ARCHIVE).first
    File.write(File.join(pair_dir(first), archive), "changed by hand", mode: "a")
    before = state

    code, out, err = status

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_equal [last_line(first, "ok"), "[ERROR] #{first}: pair #{id} (#{first}): #{format(RECOVERY, Shellwords.escape(first))}",
      last_line(second, "ok"), "[OK] #{second}: nothing to synchronize"], out.lines(chomp: true)
    assert_equal before, state
  end

  # A refusal before Unison stops the whole simulation: every pair keeps its last result.
  def test_a_git_repository_inside_a_shared_path_is_an_error_with_the_last_results
    first, second = trees("first", "second")
    synchronized
    git(sandbox, "init", "-q", File.join(first, "memory/tool"))
    refusal = "#{first}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it"
    before = state

    code, out, err = status

    assert_equal [20, "wt: #{refusal}\n"], [code, err]
    assert_equal ["[ERROR] #{refusal}", last_line(first, "ok"), last_line(second, "ok")], out.lines(chomp: true)
    assert_equal before, state

    assert_equal 20, wt("sync", "--all", dir: @main).first
    code, out, err = status

    assert_equal [20, "wt: #{refusal}\n"], [code, err]
    assert_equal ["[ERROR] #{refusal}", last_line(first, "error"), "[LAST ERROR] #{first}: #{refusal}",
      last_line(second, "error"), "[LAST ERROR] #{second}: #{refusal}"], out.lines(chomp: true)
  end

  def test_a_worktree_with_a_file_of_its_own_needs_an_attach
    tree = trees("tree").first
    write_file(@main, "memory/a.md", "a\n")
    write_file(tree, "memory/mine.md", "mine\n")

    code, out, err = status

    assert_equal [10, "wt: #{UNREGISTERED}\n"], [code, err]
    assert_equal ["[UNREGISTERED] #{tree}: its shared files differ from the hub: memory/mine.md",
      "  action: wt attach #{Shellwords.escape(tree)}"], out.lines(chomp: true)
    refute_path_exists marker(tree)
    assert_empty registry
  end

  def test_a_worktree_without_shared_files_would_be_registered_and_is_not
    tree = trees("tree").first
    write_files({"memory/a.md" => "a\n", "CLAUDE.md" => "rules\n"}, @main)

    code, out, err = status

    assert_equal [0, ""], [code, err]
    assert_equal ["[PENDING] #{tree}: not registered yet; wt sync will register it",
      "[PENDING] #{tree}: create CLAUDE.md", "[PENDING] #{tree}: create memory/a.md"], out.lines(chomp: true)
    refute_path_exists marker(tree)
    assert_empty registry
    assert_empty Dir.children(File.join(@state, "pairs"))
    refute_path_exists results_path
  end

  # A directory with nothing below it is created by the registration too: the simulation lists it,
  # and only it, not the directories above files (finding #10 of the review of PR #5).
  def test_an_empty_directory_would_be_created_by_the_registration
    tree = trees("tree").first
    write_file(@main, "memory/a.md", "a\n")
    FileUtils.mkdir_p(File.join(@main, "memory", "empty", "deeper"))
    FileUtils.mkdir_p(File.join(@main, "memory", "full"))
    write_file(@main, "memory/full/f.md", "f\n")
    expected = ["create memory/a.md", "create memory/empty/deeper", "create memory/full/f.md"]

    [status, wt("sync", "--dry-run", dir: tree)].each do |code, out, err|
      assert_equal [0, ""], [code, err]
      assert_equal expected, out.lines(chomp: true).grep(/: create /).map { it.split(": ", 2).last }.sort
    end
    assert_equal 0, wt("sync", dir: tree).first
    assert_path_exists File.join(tree, "memory", "empty", "deeper")
  end

  def test_only_pending_changes_exit_with_0
    tree = trees("tree").first
    synchronized("memory/keep.md" => "keep\n", "memory/b.md" => "b\n", "memory/c.md" => "c\n")
    write_file(@main, "memory/h.md", "h\n")
    write_file(tree, "memory/b.md", "b, worktree\n")
    File.delete(File.join(tree, "memory/c.md"))

    code, out, err = status

    assert_equal [0, ""], [code, err]
    lines = out.lines(chomp: true)

    assert_equal last_line(tree, "ok"), lines.first
    assert_equal ["create memory/h.md", "delete memory/c.md", "update memory/b.md"].map { "[PENDING] #{tree}: #{it}" },
      lines.drop(1).sort
  end

  # A missing pair shows its last result, which does not count (decision of the user of 2026-12-13).
  def test_missing_worktrees_are_shown_and_do_not_count
    kept, gone, pruned = trees("kept", "gone", "pruned")
    synchronized
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(gone, "memory/a.md", "a, gone\n")

    assert_equal 10, wt("sync", dir: gone).first
    write_file(@main, "memory/a.md", "a\n")
    ids = [gone, pruned].map { pair_id(it) }
    git(@main, "worktree", "remove", "--force", gone)
    FileUtils.rm_rf(pruned)
    never = trees("never").first
    FileUtils.rm_rf(never)

    code, out, err = status

    assert_equal [0, ""], [code, err], out
    assert_equal [last_line(kept, "ok"), "[OK] #{kept}: nothing to synchronize",
      "[MISSING] #{gone}: pair #{ids[0]} has no usable worktree (removed, prunable, moved or created again); " \
      "last result #{results.fetch(ids[0])["time"]} conflict; the next wt sync deletes it",
      "[LAST CONFLICT] #{gone}: memory/a.md (merge conflict)",
      "[MISSING] #{pruned}: pair #{ids[1]} has no usable worktree (removed, prunable, moved or created again); " \
      "last result #{results.fetch(ids[1])["time"]} ok",
      "[MISSING] #{never}: missing or prunable worktree, not registered"], out.lines(chomp: true)
  end

  def test_a_missing_pair_without_a_result_says_so
    tree = trees("tree").first
    Wt::Pairs.new(Wt::Repository.discover(@main)).register(tree)
    id = pair_id(tree)
    git(@main, "worktree", "remove", "--force", tree)

    assert_equal [0, "[MISSING] #{tree}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
                     "no result yet; the next wt sync deletes it\n", ""], status
  end

  def test_worktree_limits_the_report_and_the_code_to_one_pair
    first, second = trees("first", "second")
    # memory/keep.md stays, or the deletion would empty memory/ and stop on confirmbigdel (E30).
    synchronized("memory/a.md" => "a\n", "memory/keep.md" => "keep\n")
    write_file(@main, "memory/a.md", "a, hub\n")
    File.delete(File.join(second, "memory/a.md"))
    expected = [last_line(first, "ok"), "[PENDING] #{first}: update memory/a.md"]

    [first, "../first", "#{first}/"].each do |argument|
      code, out, err = status("--worktree", argument)

      assert_equal [0, ""], [code, err], argument
      assert_equal expected, out.lines(chomp: true), argument
    end
    code, out, = status("--worktree", "../first", dir: second)

    assert_equal 0, code, out
    assert_equal expected, out.lines(chomp: true)

    code, out, err = status("--worktree", second)

    assert_equal [10, "wt: #{CONFLICT}\n"], [code, err]
    assert_equal [last_line(second, "ok"), "[CONFLICT] #{second}: memory/a.md (conflicting updates)"],
      out.lines(chomp: true)
  end

  def test_worktree_of_a_missing_pair_shows_only_its_missing_line
    kept, gone = trees("kept", "gone")
    synchronized
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(gone, "memory/a.md", "a, gone\n")

    assert_equal 10, wt("sync", dir: gone).first
    id = pair_id(gone)
    git(@main, "worktree", "remove", "--force", gone)
    write_file(kept, "memory/a.md", "a, kept\n")

    code, out, err = status("--worktree", gone)

    # The paths of the last conflict come with it, without effect on the code (finding #8 of the
    # review of PR #5).
    assert_equal [0, ""], [code, err]
    assert_equal ["[MISSING] #{gone}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
                  "last result #{results.fetch(id)["time"]} conflict; the next wt sync deletes it",
      "[LAST CONFLICT] #{gone}: memory/a.md (merge conflict)"], out.lines(chomp: true)
  end

  # The registry and Git hold real paths, also for a worktree whose directory is gone (section 14,
  # E36): a path through a symbolic link, absolute or relative, names the same pair.
  def test_worktree_through_a_symbolic_link_names_the_same_pair
    kept = trees("kept").first
    gone = trees("gone").first
    synchronized
    id = pair_id(gone)
    link = File.join(sandbox, "link")
    File.symlink(sandbox, link)
    git(@main, "worktree", "remove", "--force", gone)
    missing = "[MISSING] #{gone}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
              "last result #{results.fetch(id)["time"]} ok; the next wt sync deletes it"

    [File.join(link, "gone"), "#{link}/gone/", "../link/gone", File.join(link, "kept", "..", "gone")].each do |path|
      assert_equal [0, "#{missing}\n", ""], status("--worktree", path), path
    end
    code, out, err = status("--worktree", File.join(link, "kept"))

    assert_equal [0, ""], [code, err]
    assert_includes out, "[OK] #{kept}: nothing to synchronize\n"
  end

  # The same through a link with a name that is not ASCII, to a worktree whose name is not UTF-8:
  # the argument comes as bytes, and the real path of the directory above it as UTF-8 text.
  def test_worktree_through_a_link_to_a_name_that_is_not_utf8
    gone = trees("gon\xE9").first
    synchronized
    id = pair_id(gone)
    link = File.join(sandbox, "lïnk")
    File.symlink(sandbox, link)
    git(@main, "worktree", "remove", "--force", gone)

    code, out, err = status("--worktree", "#{link}/gon\xE9".b)

    refute_match BACKTRACE, err.b
    assert_equal [0, ""], [code, err.b]
    assert_equal "[MISSING] #{gone}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
                 "last result #{results.fetch(id)["time"]} ok; the next wt sync deletes it\n".b, out.b
  end

  # The names that do not exist are taken as they are written: no "~" expansion, no current
  # directory for an empty value, no ".." over a missing name (finding #2 of the review of PR #5).
  def test_worktree_takes_the_missing_part_of_a_path_literally
    tree = trees("tree").first
    gone = File.join(sandbox, "pärent", "gon\xE9")
    add_worktree(@main, gone, "--detach")
    synchronized
    id = pair_id(gone)
    git(@main, "worktree", "remove", "--force", gone)
    refusal = "wt: not a linked worktree of #{@main}: "

    ["~no-such-user-of-wt", "#{sandbox}/missing/../tree", "#{sandbox}/pärent/missing/../gon\xE9".b].each do |path|
      code, out, err = status("--worktree", path)

      refute_match BACKTRACE, err.b
      assert_equal [20, "", "#{refusal}#{path}\n".b], [code, out, err.b], path
    end
    assert_equal [20, "", "#{refusal}\n"], status("--worktree=", dir: tree)
    code, out, err = status("--worktree", "#{sandbox}/pärent/gon\xE9".b)

    assert_equal [0, ""], [code, err]
    assert_match(/\A\[MISSING\] .*: pair #{id} has no usable worktree/, out.b)
  end

  def test_worktree_refuses_the_main_worktree_an_unknown_path_and_a_missing_argument
    trees("tree")
    synchronized

    assert_equal [20, "", "wt: the main worktree has no pair: #{@main}\n"], status("--worktree", @main)
    assert_equal [20, "", "wt: the main worktree has no pair: .\n"], status("--worktree", ".")
    unknown = File.join(sandbox, "unknown")

    assert_equal [20, "", "wt: not a linked worktree of #{@main}: #{unknown}\n"], status("--worktree", unknown)
    assert_equal [20, "", "wt: not a linked worktree of #{@main}: memory\n"], status("--worktree", "memory")

    code, out, err = status("--worktree")

    assert_equal [64, ""], [code, out]
    assert_equal ["wt: missing argument: --worktree", USAGE, "Run 'wt help' for more information."], err.lines(chomp: true)
    assert_equal [64, ""], status("--json", "--worktree").values_at(0, 1), "a usage error stays on stderr"
  end

  def test_json_holds_every_part_of_the_report
    first, second = trees("first", "second")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    id = pair_id(first)
    write_file(@main, "memory/a.md", "a, hub\n")
    File.delete(File.join(first, "memory/a.md"))
    write_file(first, "memory/b.md", "b, first\n")
    gone_id = pair_id(second)
    git(@main, "worktree", "remove", "--force", second)
    clean, different = trees("clean", "different")
    write_file(different, "memory/mine.md", "mine\n")

    code, out, err = status("--json")

    assert_equal [10, ""], [code, err]
    assert_equal 1, out.lines.size
    document = JSON.parse(out)

    assert_equal({"ok" => false, "code" => 10, "message" => CONFLICT, "errors" => [], "leftovers" => []},
      document.except("pairs", "unregistered", "missing"))
    last = {"time" => results.fetch(id)["time"], "outcome" => "ok", "conflicts" => [], "errors" => []}

    assert_equal [{"worktree" => clean, "id" => nil, "last" => nil, "would_register" => true, "outcome" => "pending",
                   "pending" => [{"path" => "memory/a.md", "change" => "create"},
                     {"path" => "memory/b.md", "change" => "create"}],
                   "conflicts" => [], "errors" => []},
      {"worktree" => first, "id" => id, "last" => last, "would_register" => false, "outcome" => "conflict",
       "pending" => [{"path" => "memory/b.md", "change" => "update"}],
       "conflicts" => [{"path" => "memory/a.md", "reason" => "conflicting updates", "id" => nil, "action" => nil}],
       "errors" => []}], document["pairs"].sort_by { it["worktree"] }
    assert_equal [{"worktree" => different, "paths" => ["memory/mine.md"], "permissions" => [],
                   "action" => "wt attach #{Shellwords.escape(different)}"}], document["unregistered"]
    assert_equal [{"worktree" => second, "id" => gone_id,
                   "last" => {"time" => results.fetch(gone_id)["time"], "outcome" => "ok", "conflicts" => [],
                              "errors" => []}, "orphan" => true}], document["missing"]
  end

  def test_json_of_the_last_errors_and_conflicts
    tree = trees("tree").first
    synchronized
    id = pair_id(tree)
    write_file(@main, "memory/a.md", "a, hub\n")
    write_file(tree, "memory/a.md", "a, worktree\n")

    assert_equal 10, wt("sync", dir: tree).first
    code, out, = status("--json")
    last = JSON.parse(out)["pairs"].first["last"]

    assert_equal 10, code
    assert_equal({"time" => results.fetch(id)["time"], "outcome" => "conflict",
                   "conflicts" => [{"path" => "memory/a.md", "reason" => "merge conflict"}],
                   "errors" => []}, last)

    git(tree, "init", "-q", "memory/tool")
    refusal = "#{tree}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it"
    assert_equal 20, wt("sync", dir: tree).first
    code, out, err = status("--json")
    document = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    assert_equal [false, 20, refusal, [refusal]], document.values_at("ok", "code", "message", "errors")
    assert_equal [{"worktree" => tree, "id" => id,
                   "last" => {"time" => results.fetch(id)["time"], "outcome" => "error", "conflicts" => [],
                              "errors" => [{"path" => nil, "reason" => refusal}]},
                   "would_register" => false, "outcome" => nil, "pending" => [], "conflicts" => [], "errors" => []}],
      document["pairs"]
  end

  # A hook that asked for JSON reads stdout: an error before the report is a document too.
  def test_json_prints_a_document_also_for_an_error_before_the_report
    plain = create_repo("plain")
    assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], wt("status", dir: plain)
    code, out, err = wt("status", "--json", dir: plain)

    assert_equal [20, ""], [code, err]
    assert_equal({"ok" => false, "code" => 20, "message" => "wt is not initialized in this repository: run 'wt init'"},
      JSON.parse(out))
    refute_path_exists File.join(plain, ".git", "unison")

    tree = trees("tree").first
    code, out, err = status("--json", "--worktree", @main)

    assert_equal [20, ""], [code, err]
    assert_equal({"ok" => false, "code" => 20, "message" => "the main worktree has no pair: #{@main}"}, JSON.parse(out))
    code, out, = status("--json", "--worktree", "#{tree}-other")

    assert_equal 20, code
    assert_equal "not a linked worktree of #{@main}: #{tree}-other", JSON.parse(out)["message"]
  end

  def test_a_held_lock_stops_after_the_timeout
    trees("tree")
    synchronized
    configure(lock_timeout_seconds: 0)
    before = state
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      code, out, err = status

      assert_equal [11, ""], [code, out]
      assert_match(/\Awt: another wt process holds the lock .*\n\z/, err)

      code, out, err = status("--json")
      document = JSON.parse(out)

      assert_equal [11, ""], [code, err]
      assert_equal [false, 11], document.values_at("ok", "code")
      assert_includes document["message"], "another wt process holds the lock"
    end
    assert_equal before, state
  end

  def test_quiet_shows_only_what_needs_an_action
    first, second, gone = trees("first", "second", "gone")
    synchronized("memory/a.md" => "a\n", "memory/b.md" => "b\n")
    git(@main, "worktree", "remove", "--force", gone)

    assert_equal [0, "", ""], status("--quiet")

    # A delete/modify, which the simulation still finds in conflict: a merge would be a pending change.
    write_file(@main, "memory/a.md", "a, hub\n")
    File.delete(File.join(first, "memory/a.md"))

    assert_equal 10, wt("sync", dir: first).first
    write_file(second, "memory/b.md", "b, second\n")
    different = trees("different").first
    write_file(different, "memory/mine.md", "mine\n")

    code, out, err = status("--quiet")

    assert_equal [10, "wt: #{CONFLICT}\n"], [code, err]
    assert_equal ["[LAST CONFLICT] #{first}: memory/a.md (conflicting updates)",
      "[CONFLICT] #{first}: memory/a.md (conflicting updates)", "  id: #{conflict_id("memory/a.md")}",
      "  action: wt resolve memory/a.md --worktree #{Shellwords.escape(first)} --manual",
      "[UNREGISTERED] #{different}: its shared files differ from the hub: memory/mine.md",
      "  action: wt attach #{Shellwords.escape(different)}"], out.lines(chomp: true)

    git(sandbox, "init", "-q", File.join(second, "memory/tool"))
    assert_equal 20, wt("sync", "--all", dir: @main).first
    refusal = "#{second}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it"
    code, out, = status("--quiet")

    assert_equal 20, code
    assert_equal ["[ERROR] #{refusal}", "[LAST ERROR] #{first}: #{refusal}", "[LAST ERROR] #{second}: #{refusal}"],
      out.lines(chomp: true)
  end

  # A file that is not the JSON that Pairs#record writes is an error of every pair.
  def test_results_that_are_not_valid_are_an_error_and_stay_as_they_are
    tree = trees("tree").first
    synchronized
    message = "#{results_path}: invalid results; the next wt sync writes it again"

    ["not json\n", JSON.generate("version" => 2, "pairs" => {}), JSON.generate("version" => 1, "pairs" => [])].each do |content|
      File.write(results_path, content)
      code, out, err = status

      assert_equal [20, "wt: #{message}\n"], [code, err], content
      assert_equal ["[ERROR] #{message}", "[OK] #{tree}: nothing to synchronize"], out.lines(chomp: true), content
      assert_equal content, File.read(results_path)
      assert_equal [20, [message]], JSON.parse(status("--json")[1]).values_at("code", "errors")
    end

    assert_equal 0, wt("sync", dir: tree).first
    assert_equal 0, status.first
  end

  # An entry that is not what Pairs#record writes is an error of its pair only, and the next sync
  # leaves it out (decision of the user of 2026-12-13; findings #3, #4 and #7 of the review of PR #5).
  def test_an_entry_that_is_not_valid_is_an_error_of_its_pair_only
    first, second = trees("first", "second")
    synchronized
    id = pair_id(second)
    entry = results.fetch(id)
    message = "#{results_path}: the last result of pair #{id} is not valid; the next wt sync writes it again"
    invalid = [entry.merge("outcome" => "unknown"), entry.merge("conflicts" => [{"path" => "*not base64*", "reason" => "x"}]),
      entry.except("time"), entry.merge("time" => "not a date"), entry.merge("errors" => [{"path" => nil}]), "not an entry"]

    invalid.each do |changed|
      File.write(results_path, JSON.generate("version" => 1, "pairs" => results.merge(id => changed)))
      before = File.read(results_path)
      code, out, err = status

      assert_equal [20, "wt: #{message}\n"], [code, err], changed.inspect
      assert_equal ["[ERROR] #{message}", last_line(first, "ok"), "[OK] #{first}: nothing to synchronize",
        "[OK] #{second}: nothing to synchronize"], out.lines(chomp: true), changed.inspect
      assert_equal [0, ""], status("--worktree", first).values_at(0, 2), changed.inspect
      assert_equal before, File.read(results_path)
    end

    # The sync of the other pair rewrites the file without the entry that is not valid.
    assert_equal 0, wt("sync", dir: first).first
    assert_equal [pair_id(first)], results.keys
    assert_equal [0, ""], status.values_at(0, 2)
  end

  # The entry of a removed worktree that is not valid does not count, as its last result would
  # not; the next sync leaves it out, and the recovery that the message promises is true.
  def test_an_entry_that_is_not_valid_of_a_removed_worktree
    kept = trees("kept").first
    gone = trees("gone").first
    synchronized
    id = pair_id(gone)
    File.write(results_path, JSON.generate("version" => 1, "pairs" => results.merge(id => {"outcome" => "ok"})))
    git(@main, "worktree", "remove", "--force", gone)

    code, out, err = status

    assert_equal [0, ""], [code, err]
    assert_includes out, "[MISSING] #{gone}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
                          "last result not valid; the next wt sync deletes it\n"

    # ICH-729: the sync deletes the orphan pair with its entry, as the line said.
    assert_equal 0, wt("sync", "--all", dir: @main).first
    assert_equal [[pair_id(kept)], [pair_id(kept)]], [results.keys, registry.map { it["id"] }]
    refute_includes status[1], "[MISSING]"
  end

  # A results.json that wt cannot read is an error too: no last result is known, none is shown.
  def test_results_that_cannot_be_read_are_an_error
    tree = trees("tree").first
    synchronized
    File.chmod(0o000, results_path)
    code, out, err = status
    File.chmod(0o600, results_path)

    assert_equal 20, code
    assert_equal "wt: cannot read #{results_path}: Permission denied @ rb_sysopen - #{results_path}\n", err
    assert_equal ["[ERROR] cannot read #{results_path}: Permission denied @ rb_sysopen - #{results_path}",
      "[OK] #{tree}: nothing to synchronize"], out.lines(chomp: true)
  end

  # A state directory that wt cannot enter is not an empty state: the pair with a conflict in its
  # last result must not look clean or unregistered (finding #1 of the review of PR #5).
  def test_a_state_directory_that_cannot_be_entered_is_an_error
    tree = trees("tree").first
    synchronized
    write_file(@main, "memory/a.md", "hub\n")
    write_file(tree, "memory/a.md", "worktree\n")
    assert_equal 10, wt("sync", dir: tree).first
    write_file(tree, "memory/a.md", "hub\n")
    state_dir = File.join(@state, "state")
    File.chmod(0o000, state_dir)
    runs = [status, status("--json"), wt("sync", dir: tree)]
    File.chmod(0o700, state_dir)

    message = "cannot read #{registry_path}: Permission denied @ rb_sysopen - #{registry_path}"
    assert_equal [20, "", "wt: #{message}\n"], runs[0]
    assert_equal [20, {"ok" => false, "code" => 20, "message" => message}, ""],
      [runs[1][0], JSON.parse(runs[1][1]), runs[1][2]]
    assert_equal [20, "wt: #{message}\n"], runs[2].values_at(0, 2)
    assert_equal "hub\n", File.read(File.join(tree, "memory/a.md"))
    assert_equal [pair_id(tree)], registry.map { it["id"] }
  end

  # A marker that wt cannot read leaves the pair of that worktree unverifiable, not missing, and an
  # error of that pair only: the other pairs are simulated and synchronized (finding #5 of the
  # review of PR #5).
  def test_a_marker_that_cannot_be_read_is_an_error_of_its_pair_only
    first, second = trees("first", "second")
    synchronized
    write_file(second, "memory/s.md", "second\n")
    error = "[ERROR] #{first}: cannot read the marker of #{first}: Permission denied @ rb_sysopen - #{marker(first)}"
    expected = [last_line(first, "ok"), error, last_line(second, "ok"), "[PENDING] #{second}: create memory/s.md"]
    File.chmod(0o000, marker(first))
    code, out, err = status
    sync_code, sync_out, = wt("sync", "--all", dir: @main)
    File.chmod(0o600, marker(first))

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_equal expected, out.lines(chomp: true)
    assert_equal 20, sync_code, sync_out
    assert_includes sync_out, "#{error}\n"
    assert_equal "second\n", File.read(File.join(@main, "memory/s.md"))
    assert_equal "ok", results.fetch(pair_id(second))["outcome"]
  end

  # A copy that a killed simulation left behind is removed by the next command, under the lock.
  # Also by a status of a missing pair, which runs no simulation (finding #9 of the review of PR #5).
  def test_a_copy_left_behind_is_removed_by_status_and_by_sync
    tree = trees("tree").first
    gone = trees("gone").first
    synchronized
    git(@main, "worktree", "remove", "--force", gone)
    # The status of the missing pair comes before the sync, which deletes that pair (ICH-729).
    [["status"], ["status", "--worktree", gone], ["sync"]].each do |command|
      write_file(tmp, "0123456789abcdef/ar#{"0" * 32}", "left behind\n")

      assert_equal [0, ""], wt(*command, dir: tree).values_at(0, 2), command.inspect
      refute_path_exists tmp, command.inspect
    end
  end

  # A shared path that is a file, deleted in the worktree: the simulation runs again without
  # confirmbigdel (section 14, E32), on the copy.
  def test_a_shared_file_deleted_in_the_worktree_is_a_pending_deletion
    tree = trees("tree").first
    synchronized("handoff.md" => "next\n", "CLAUDE.md" => "rules\n", "memory/a.md" => "a\n")
    File.delete(File.join(tree, "handoff.md"))
    before = state

    code, out, err = status

    assert_equal [0, ""], [code, err]
    assert_equal [last_line(tree, "ok"), "[PENDING] #{tree}: delete handoff.md"], out.lines(chomp: true)
    assert_equal before, state
    assert_equal "next\n", File.read(File.join(@main, "handoff.md"))
  end

  # The Ctrl-C of a terminal reaches wt and Unison together while Unison simulates on the copy: the
  # copy goes, the archives stay. 15000 files keep Unison running for about 0.15 s after its log.
  def test_a_sigint_during_the_simulation_removes_the_copy
    tree = trees("tree").first
    synchronized
    15_000.times { write_file(@main, "memory/many/f#{it}.md", "#{it}\n") }
    before = state
    err = File.join(sandbox, "status.err")
    pid = Process.spawn(clean_env, *wt_command("status"), chdir: tree, pgroup: true, unsetenv_others: true,
      out: File::NULL, err:)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    until Dir.glob(File.join(tmp, "*", "unison.log")).any?
      flunk "Unison did not start" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      flunk "wt ended before Unison wrote its log" if Process.wait(pid, Process::WNOHANG)
      sleep 0.005
    end
    Process.kill("INT", -pid)
    _, process = Process.wait2(pid)

    assert_equal [130, "wt: interrupted\n"], [process.exitstatus, File.read(err)]
    refute_path_exists tmp
    assert_equal before, state
  end

  HostilePaths::NAMES.each do |name|
    define_method(:"test_status_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      # The superproject has no linked worktree of its own.
      add_worktree(hostile.main, File.join(sandbox, "extra"), "--detach")
      write_file(hostile.main, "memory/a.md", "a\n")

      if hostile.unison_refusal
        # The hub itself has a line break (E35): no pair runs, and status says why, with 20.
        assert_equal 20, wt("sync", "--all", dir: hostile.main).first
        code, out, err = wt_in(hostile, "status")

        refute_match BACKTRACE, err
        assert_equal 20, code
        assert_match(/\A\[ERROR\] .*#{Regexp.escape(hostile.unison_refusal)}/, out)
        assert_includes err, hostile.unison_refusal
        refute_path_exists File.join(hostile.dir, "memory")
        return
      end

      assert_equal 0, wt("sync", "--all", dir: hostile.main).first
      write_file(hostile.main, "memory/a.md", "a, hub\n")
      listed = git(hostile.main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /)
      trees = listed.drop(1).map { it.delete_prefix("worktree ".b).force_encoding(Encoding::UTF_8) }

      code, out, err = wt_in(hostile, "status")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
      else
        assert_equal [0, ""], [code, err], out
        trees.each { assert_includes out.b, "[PENDING] #{it}: update memory/a.md\n".b }
      end

      code, out, err = wt_in(hostile, "status", "--json")
      document = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      refute_match BACKTRACE, err
      assert_equal [hostile.refusal ? 20 : 0, ""], [code, err]
      if hostile.refusal
        assert_includes document["message"], hostile.refusal
      else
        assert_equal trees.map(&:scrub).sort, document["pairs"].map { it["worktree"] }.sort
        document["pairs"].each { assert_equal [{"path" => "memory/a.md", "change" => "update"}], it["pending"] }
      end
    end
  end

  # WtCommand starts wt with LC_ALL=C: the names below go through without a locale.
  def test_a_conflict_on_a_name_that_is_not_utf8
    tree = trees("tree").first
    name = "memory/caf\xE9.md"
    synchronized("memory/a.md" => "a\n", name => "base\n")
    # A delete/modify is a conflict for the simulation; a file added on both sides is a merge.
    write_file(@main, name, "hub\n")
    File.delete(File.join(tree, name))
    added = "memory/n\xE9w.md"
    write_file(@main, added, "hub\n")
    write_file(tree, added, "worktree\n")

    code, out, err = status(env: {"LC_ALL" => "C"})

    assert_equal [10, "wt: #{CONFLICT}\n"], [code, err]
    assert_includes out.b, "[CONFLICT] #{tree}: #{name} (conflicting updates)\n".b
    assert_includes out.b, "[PENDING] #{tree}: merge #{added}\n".b
    code, out, = status("--json")

    assert_equal 10, code
    pair = JSON.parse(out)["pairs"].first

    assert_equal [{"path" => "memory/caf\uFFFD.md", "reason" => "conflicting updates", "id" => nil, "action" => nil}], pair["conflicts"]
    assert_equal [{"path" => "memory/n\uFFFDw.md", "change" => "merge"}], pair["pending"]

    # With an entry the command of `wt resolve` quotes the name by bytes (ICH-742).
    assert_equal 10, wt("sync", dir: tree).first
    id = conflict_id(name)
    code, out, = status(env: {"LC_ALL" => "C"})

    assert_equal 10, code
    assert_includes out.b, "[CONFLICT] #{tree}: #{name} (conflicting updates)\n  id: #{id}\n  " \
                           "action: wt resolve memory/caf\\\xE9.md --worktree #{Shellwords.escape(tree)} --manual\n".b
    conflicts = JSON.parse(status("--json")[1])["pairs"].first["conflicts"]

    assert_includes conflicts, {"path" => "memory/caf\uFFFD.md", "reason" => "conflicting updates", "id" => id,
                                "action" => "wt resolve memory/caf\\\uFFFD.md --worktree #{Shellwords.escape(tree)} --manual"}
  end

  # A hook, an alias or `git rebase --exec` hands GIT_DIR to wt: it must not read another repository.
  def test_inherited_git_variables_of_another_repository_do_not_change_the_report
    tree = trees("tree").first
    synchronized
    write_file(@main, "memory/a.md", "a, hub\n")
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)
    before = snapshot(other)

    code, out, err = status(dir: tree, env: {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})

    assert_equal [0, ""], [code, err]
    assert_equal [last_line(tree, "ok"), "[PENDING] #{tree}: update memory/a.md"], out.lines(chomp: true)
    assert_equal before, snapshot(other)
  end

  def test_the_name_of_a_worktree_below_the_hub_is_relative
    tree = add_worktree(@main, File.join(@main, ".claude/worktrees/a b"), "--detach")
    synchronized
    write_file(tree, "memory/a.md", "a, worktree\n")

    code, out, = status

    assert_equal 0, code
    assert_equal [last_line(tree, "ok").sub(tree, ".claude/worktrees/a b"), "[PENDING] .claude/worktrees/a b: update memory/a.md"],
      out.lines(chomp: true)
  end

  def test_help_shows_the_options_of_status
    [%w[help status], %w[status --help]].each do |args|
      code, out, err = wt(*args, dir: @main)

      assert_equal [0, ""], [code, err], args.join(" ")
      assert_equal USAGE, out.lines(chomp: true).first
      OPTIONS.each { assert_includes out, it }
    end
    assert_equal [64, ""], status("extra").values_at(0, 1)
  end
end
