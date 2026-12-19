# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"
require_relative "../support/conflict_entries"

# `wt attach`: the explicit registration of a linked worktree, whose first synchronization is a union
# (WT_PLAN.md, sections 3, 7 and 8), with real Git worktrees and the real Unison.
class AttachTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths
  include ConflictEntries

  ARCHIVE = /\Aar\h{32}\z/
  BACKTRACE = /\.rb:\d+:in /
  USAGE = "Usage: wt attach [<path>]"
  MAIN = "wt: the main worktree has no pair: nothing to attach\n"
  CONFLICT_MESSAGE = "wt: unresolved conflict: the conflicting paths were left as they are\n"
  UNION = "starts a new base: a union, where a file deleted since the last synchronization comes back and a file " \
          "changed on one side only becomes a conflict"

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

  def attach(*args, dir: @tree, env: {}) = wt("attach", *args, dir:, env:)

  def read(dir, relative) = File.read(File.join(dir, relative))

  # The line under a conflict with an entry that names `wt resolve` (ICH-742).
  def action(path) = "  action: wt resolve #{Shellwords.escape(path)} --worktree #{Shellwords.escape(@tree)} --manual"

  def registry_path = File.join(@state, "state", "pairs.json")

  def registry = File.exist?(registry_path) ? JSON.parse(File.read(registry_path))["pairs"] : []

  def results = JSON.parse(File.read(File.join(@state, "state", "results.json")))["pairs"]

  def pair_dirs = Dir.children(File.join(@state, "pairs")).sort

  def marker(tree = @tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree = @tree) = File.read(marker(tree)).chomp

  # The registry and the pair directories: a refusal leaves both as they are.
  def registrations = [registry, pair_dirs]

  # Writes +files+ ({ relative => content }) in every directory of +dirs+.
  def write_files(files, *dirs)
    dirs.each { |dir| files.each { |relative, content| write_file(dir, relative, content) } }
  end

  # The shared files of a replica: relative path => content, or :directory.
  def contents(dir)
    entries = Dir.glob(%w[CLAUDE.md handoff.md memory memory/**/*], File::FNM_DOTMATCH, base: dir).reject { it.end_with?("/.") }
    entries.sort.to_h do |entry|
      path = File.join(dir, entry)
      [entry, File.directory?(path) ? :directory : File.read(path)]
    end
  end

  # The id of the new pair that the first line of +out+ reports for +tree+, after the [DELETED] lines
  # of the generations it replaced.
  def registered(out, tree = @tree, shown: tree)
    id = out[/\A(?:\[DELETED\] [^\n]*\n)*\[REGISTERED\] #{Regexp.escape(shown)}: new pair (\h{16})\n/, 1]

    assert id, out
    assert_equal "#{id}\n", File.read(marker(tree))
    assert_equal [tree].pack("m0"), registry.find { it["id"] == id }&.fetch("worktree")
    assert_path_exists File.join(@state, "pairs", id)
    id
  end

  # T02
  def test_t02_attach_registers_a_new_worktree_and_copies_the_files_of_the_hub
    write_files({"CLAUDE.md" => "rules\n", "memory/a.md" => "a\n"}, @main)

    code, out, err = attach(@tree, dir: @main)

    assert_equal [0, ""], [code, err]
    id = registered(out)

    assert_equal ["[REGISTERED] #{@tree}: new pair #{id}", "[OK] #{@tree}: synchronization complete"], out.lines(chomp: true)
    assert_equal({"CLAUDE.md" => "rules\n", "memory" => :directory, "memory/a.md" => "a\n"}, contents(@tree))
    refute_empty registry.first["archives"]
    assert_equal [[id], [id]], [registry.map { it["id"] }, pair_dirs]
    assert_equal ["ok", 0], results.fetch(id).values_at("outcome", "code")

    code, out, err = wt("status", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out, "[OK] #{@tree}: nothing to synchronize\n"
  end

  # Without <path>, the worktree of the current directory, also from a subdirectory.
  def test_attach_without_a_path_attaches_the_worktree_of_the_current_directory
    write_file(@main, "memory/a.md", "a\n")
    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    subdirectory = FileUtils.mkdir_p(File.join(other, "src/deep")).first

    code, out, err = attach

    assert_equal [0, ""], [code, err]
    registered(out)

    code, out, err = attach(dir: subdirectory)

    assert_equal [0, ""], [code, err]
    registered(out, other)
    assert_equal ["a\n", "a\n"], [read(@tree, "memory/a.md"), read(other, "memory/a.md")]
    assert_equal 2, registry.size
  end

  # The first synchronization of a new pair is a union: nothing is deleted, a file on one side only
  # is copied, a file that differs stays as it is on both sides and is a conflict.
  def test_the_first_synchronization_is_a_union
    write_files({"CLAUDE.md" => "rules\n", "memory/hub.md" => "hub\n", "memory/differs.md" => "hub version\n",
                 "memory/mode.md" => "same\n", "memory/kind" => "a file in the hub\n"}, @main)
    write_files({"handoff.md" => "next\n", "memory/tree.md" => "tree\n", "memory/differs.md" => "tree version\n",
                 "memory/mode.md" => "same\n", "memory/kind/inside.md" => "a directory in the worktree\n"}, @tree)
    File.chmod(0o644, File.join(@main, "memory/mode.md"))
    File.chmod(0o600, File.join(@tree, "memory/mode.md"))

    code, out, err = attach

    assert_equal [10, CONFLICT_MESSAGE], [code, err]
    id = registered(out)

    assert_equal ["[REGISTERED] #{@tree}: new pair #{id}",
      "[CONFLICT] #{@tree}: memory/differs.md (no common base)", "  id: #{conflict_id("memory/differs.md")}",
      action("memory/differs.md"),
      "[CONFLICT] #{@tree}: memory/kind (conflicting updates)", "  id: #{conflict_id("memory/kind")}", action("memory/kind"),
      "[CONFLICT] #{@tree}: memory/mode.md (properties changed on both sides)", "  id: #{conflict_id("memory/mode.md")}",
      action("memory/mode.md"),
      "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    copied = {"CLAUDE.md" => "rules\n", "handoff.md" => "next\n", "memory/hub.md" => "hub\n", "memory/tree.md" => "tree\n"}
    [@main, @tree].each { assert_equal copied, contents(it).slice(*copied.keys), it }
    assert_equal ["hub version\n", "tree version\n"], [read(@main, "memory/differs.md"), read(@tree, "memory/differs.md")]
    assert_equal ["a file in the hub\n", "a directory in the worktree\n"],
      [read(@main, "memory/kind"), read(@tree, "memory/kind/inside.md")]
    assert_equal [0o644, 0o600], [@main, @tree].map { File.stat(File.join(it, "memory/mode.md")).mode & 0o777 }
    assert_equal "conflict", results.fetch(id)["outcome"]
  end

  # A registered pair whose archives are the ones its last run left is synchronized as `wt sync`
  # does (decision of the user of 2026-12-13): no new generation.
  def test_attach_twice_keeps_the_pair_and_synchronizes_it
    write_file(@main, "memory/a.md", "a\n")
    code, out, = attach
    id = registered(out)

    assert_equal 0, code
    write_file(@main, "memory/a.md", "a, edited in the hub\n")
    before = [registry.map { it.slice("id", "worktree") }, pair_dirs, File.read(marker)]

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], attach
    assert_equal before, [registry.map { it.slice("id", "worktree") }, pair_dirs, File.read(marker)]
    assert_equal [id], pair_dirs
    assert_equal "a, edited in the hub\n", read(@tree, "memory/a.md")
  end

  def test_attach_keeps_the_pair_that_sync_all_registered
    write_file(@main, "memory/a.md", "a\n")
    assert_equal 0, wt("sync", "--all", dir: @main).first
    id = pair_id

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], attach
    assert_equal [[id], [id], id], [registry.map { it["id"] }, pair_dirs, pair_id]
  end

  def test_attach_after_a_conflict_keeps_the_pair
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@tree, "memory/a.md", "tree\n")
    code, out, = attach
    id = registered(out)

    assert_equal 10, code
    write_file(@main, "memory/a.md", "tree\n")

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], attach
    assert_equal [[id], [id], id], [registry.map { it["id"] }, pair_dirs, pair_id]
  end

  # T20: the worktree created again on the same path never reads the archives of the old one.
  def test_t20_a_worktree_created_again_on_the_same_path_gets_a_new_generation
    write_files({"CLAUDE.md" => "rules\n", "handoff.md" => "next\n", "memory/a.md" => "a\n", "memory/b.md" => "b\n",
                 "memory/c.md" => "c\n"}, @main)
    code, out, = attach
    old = registered(out)

    assert_equal 0, code
    git(@main, "worktree", "remove", "--force", @tree)
    add_worktree(@main, @tree, "--detach")
    write_files({"CLAUDE.md" => "rules\n", "handoff.md" => "next, again\n", "memory/a.md" => "a\n",
                 "memory/b.md" => "b, again\n"}, @tree)
    hub = contents(@main)

    code, out, err = attach

    assert_equal [10, CONFLICT_MESSAGE], [code, err]
    id = registered(out)

    refute_equal old, id
    assert_equal ["[DELETED] #{@tree}: pair #{old} deleted (replaced by a new registration)",
      "[REGISTERED] #{@tree}: new pair #{id}",
      "[CONFLICT] #{@tree}: handoff.md (no common base)", "  id: #{conflict_id("handoff.md")}", action("handoff.md"),
      "[CONFLICT] #{@tree}: memory/b.md (no common base)", "  id: #{conflict_id("memory/b.md")}", action("memory/b.md"),
      "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    assert_equal hub, contents(@main)
    assert_equal "c\n", read(@tree, "memory/c.md")
    # ICH-729: the generation it replaced is deleted at once, with its last result.
    assert_equal [[id], [id], [id]], [registry.map { it["id"] }, pair_dirs, results.keys]
  end

  # After the last synchronization: a file deleted in the worktree, a new file and a changed file in
  # the hub. Then the block puts the pair, whose id it receives, in recovery, and only `wt attach`
  # takes it out: a union with no base (decision of the user of 2026-12-13), where the deleted file
  # comes back and the changed one is a conflict. The generation in recovery is deleted at once
  # (decision of the user of 2026-12-13): only the directory of the new one is left.
  def assert_recovery(reason)
    write_files({"memory/keep.md" => "keep\n", "memory/gone.md" => "gone\n", "memory/changed.md" => "changed\n"}, @main)
    code, out, = attach
    old = registered(out)

    assert_equal 0, code
    File.delete(File.join(@tree, "memory/gone.md"))
    write_file(@main, "memory/new.md", "new\n")
    write_file(@main, "memory/changed.md", "changed in the hub\n")
    yield old
    message = "pair #{old} (#{@tree}): #{reason}; recovery needed, nothing was synchronized; " \
              "'wt attach #{Shellwords.escape(@tree)}' #{UNION}"
    entries = registry.map { it.slice("id", "worktree") }
    error = "[ERROR] #{@tree}: #{message}\n"

    assert_equal [20, error, "wt: synchronization failed\n"], wt("sync", dir: @tree)
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code
    assert_includes out, error
    code, out, = wt("status", dir: @main)

    assert_equal 20, code
    assert_includes out, error
    assert_equal [20, error], wt("sync", dir: @tree).first(2), "a second wt sync stays in recovery"
    assert_equal entries, registry.map { it.slice("id", "worktree") }

    code, out, err = attach(@tree, dir: @main)

    assert_equal [10, CONFLICT_MESSAGE], [code, err]
    id = registered(out)

    refute_equal old, id
    assert_equal ["[DELETED] #{@tree}: pair #{old} deleted (replaced by a new registration)",
      "[REGISTERED] #{@tree}: new pair #{id}",
      "[CONFLICT] #{@tree}: memory/changed.md (no common base)", "  id: #{conflict_id("memory/changed.md")}",
      action("memory/changed.md"),
      "[PARTIAL] #{@tree}: other non-conflicting paths synchronized"], out.lines(chomp: true)
    back = {"memory/gone.md" => "gone\n", "memory/keep.md" => "keep\n", "memory/new.md" => "new\n"}
    [@main, @tree].each { assert_equal back, contents(it).slice(*back.keys), it }
    assert_equal ["changed in the hub\n", "changed\n"], [read(@main, "memory/changed.md"), read(@tree, "memory/changed.md")]
    assert_equal [[id], [id], [id]], [registry.map { it["id"] }, pair_dirs, results.keys]
  end

  def test_recovery_after_the_archives_disappeared
    assert_recovery("the Unison archives changed or disappeared since the last synchronization") do |id|
      dir = File.join(@state, "pairs", id)
      Dir.children(dir).grep(ARCHIVE).each { File.delete(File.join(dir, it)) }
    end
  end

  def test_recovery_after_a_run_of_unison_killed_without_an_exit_status
    assert_recovery("the last run of Unison was killed without an exit status") do
      data = JSON.parse(File.read(registry_path))
      data["pairs"].first["unverified"] = true
      File.write(registry_path, JSON.generate(data))
    end
  end

  # The worktree is outside the hub, as in T19: Git still lists it after the move once repaired.
  def test_recovery_after_the_main_worktree_moved
    assert_recovery("the main worktree moved since the last synchronization") do
      moved = File.join(sandbox, "moved")
      File.rename(@main, moved)
      git(moved, "worktree", "repair", @tree)
      @main = moved
      @state = File.join(moved, ".git", "unison")
    end
  end

  def test_recovery_after_the_state_directory_of_the_pair_disappeared
    assert_recovery("the state directory of the pair disappeared") do |id|
      FileUtils.rm_rf(File.join(@state, "pairs", id))
    end
  end

  # The simulation of wt status names the way out too.
  def test_status_names_wt_attach_when_the_state_directory_of_the_pair_disappeared
    write_file(@main, "memory/a.md", "a\n")
    attach
    FileUtils.rm_rf(File.join(@state, "pairs", pair_id))

    code, out, err = wt("status", "--worktree", @tree, dir: @main)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_includes out, "the state directory of the pair disappeared; recovery needed"
    assert_includes out, "'wt attach #{Shellwords.escape(@tree)}' starts a new base"
  end

  # The main worktree has no pair: no lock, no write, also where wt init never ran.
  # A first synchronization that fails leaves a pair without a base; the next wt attach runs the
  # union again on the same pair, without a new generation.
  def test_attach_after_a_failed_first_synchronization_keeps_the_pair
    write_file(@main, "memory/a.md", "a\n")
    no_unison = path_with_only(FileUtils.mkdir_p(File.join(sandbox, "no-unison")).first, "git")
    code, out, = attach(env: {"PATH" => no_unison})
    id = registered(out)

    assert_equal 20, code, out
    assert_nil registry.find { it["id"] == id }["archives"]
    refute_path_exists File.join(@tree, "memory/a.md")
    code, out, = attach

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n"], [code, out]
    assert_equal [[id], [id], id], [registry.map { it["id"] }, pair_dirs, pair_id]
    assert_equal "a\n", read(@tree, "memory/a.md")
  end

  # A state directory that wt may not read is an error, not a recovery (an assumption approved with
  # the plan): the pair stays, and the error is its last result, as wt sync records it.
  def test_an_unreadable_state_directory_is_the_last_result_of_the_pair
    assert_equal 0, attach.first
    id = pair_id
    dir = File.join(@state, "pairs", id)
    File.chmod(0o000, dir)
    code, out, err = attach
    File.chmod(0o700, dir)

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_match(/\A\[ERROR\] #{Regexp.escape(@tree)}: pair #{id} \(#{Regexp.escape(@tree)}\): cannot read the state directory: .*Permission denied/, out)
    refute_includes out, "wt attach"
    assert_equal [id], registry.map { it["id"] }
    assert_equal ["error", 20], results.fetch(id).values_at("outcome", "code")
  ensure
    File.chmod(0o700, dir) if dir && File.exist?(dir)
  end

  def test_attach_in_the_main_worktree_does_nothing
    before = snapshot(@state)
    subdirectory = FileUtils.mkdir_p(File.join(@main, "src")).first

    [[[], @main], [[@main], @main], [[], subdirectory], [[@main], @tree]].each do |args, dir|
      assert_equal [0, "", MAIN], attach(*args, dir:), "#{args} in #{dir}"
    end
    assert_equal before, snapshot(@state)

    plain = create_repo("plain")

    assert_equal [0, "", MAIN], attach(dir: plain)
    refute_path_exists File.join(plain, ".git", "unison")
  end

  def test_a_path_that_is_not_a_usable_linked_worktree_is_refused
    plain = FileUtils.mkdir_p(File.join(sandbox, "plain")).first
    deleted = add_worktree(@main, File.join(sandbox, "deleted"), "--detach")
    FileUtils.rm_rf(deleted)
    remade = add_worktree(@main, File.join(sandbox, "remade"), "--detach")
    FileUtils.rm_rf(remade)
    FileUtils.mkdir_p(remade)
    subdirectory = FileUtils.mkdir_p(File.join(@tree, "src")).first
    other = create_repo("other")
    foreign = add_worktree(other, File.join(sandbox, "foreign"), "--detach")
    write_file(@main, "memory/a.md", "a\n")
    before = registrations

    [plain, File.join(sandbox, "missing"), deleted, remade, subdirectory, foreign].each do |path|
      code, out, err = attach(path, dir: @main)

      assert_equal [20, ""], [code, out], path
      assert_match(/\Awt: not a usable linked worktree of #{Regexp.escape(@main)}: .*\n\z/, err)
      assert_equal before, registrations, path
    end
    refute_path_exists File.join(subdirectory, "memory")
    refute_path_exists File.join(foreign, "memory")
  end

  # +tree+ registered and synchronized, then a deletion in it that no wt sync propagated yet: the
  # first run of a new generation, a union, would bring memory/gone.md back (ICH-732). The id of its pair.
  def pending_deletion(tree = @tree)
    write_files({"memory/keep.md" => "keep\n", "memory/gone.md" => "gone\n"}, @main)
    code, out, = attach(tree, dir: @main)

    assert_equal 0, code, out
    File.delete(File.join(tree, "memory/gone.md"))
    pair_id(tree)
  end

  # The line of a worktree at +moved+ whose marker names pair +id+, registered at +old+. The report
  # names a worktree under the hub relative to it (+shown+).
  def moved_error(id, old, moved, shown = moved)
    "[ERROR] #{shown}: pair #{id} (#{old}): its worktree moved to #{moved} since the last synchronization; recovery " \
      "needed, nothing was synchronized; 'wt attach #{Shellwords.escape(moved)}' #{UNION}\n"
  end

  # ICH-732: no command that a hook or an agent runs takes the moved worktree out of recovery or
  # deletes the pair that its marker names, and the deleted file does not come back.
  def assert_stays_in_recovery(moved, error, id)
    assert_equal [20, error, "wt: synchronization failed\n"], wt("sync", dir: moved)
    2.times do
      code, out, = wt("sync", "--all", dir: @main)

      assert_equal 20, code, out
      assert_includes out, error
      refute_match(/^\[(REGISTERED|DELETED)\]/, out)
    end
    code, out, = wt("status", dir: @main)

    assert_equal 20, code
    assert_includes out, error
    code, out, = wt("remove", moved, dir: @main)

    assert_equal 20, code, out
    assert_path_exists moved
    refute_path_exists File.join(moved, "memory/gone.md")
    assert_includes pair_dirs, id
    assert_includes registry.map { it["id"] }, id
  end

  # `wt attach` at the new path leaves the recovery: a new generation, whose union brings the deleted
  # file back, and the pair of the old path deleted at once as a retired generation.
  def assert_attached_after_the_move(moved, old, id, shown = moved)
    code, out, err = attach(moved, dir: @main)

    assert_equal [0, ""], [code, err]
    new = registered(out, moved, shown:)

    assert_equal ["[DELETED] #{old}: pair #{id} deleted (replaced by a new registration)", "[REGISTERED] #{shown}: new pair #{new}"],
      out.lines(chomp: true).first(2)
    assert_equal [[[new, [moved].pack("m0")]], [new]], [registry.map { it.values_at("id", "worktree") }, pair_dirs]
    assert_equal "gone\n", read(moved, "memory/gone.md")
    assert_equal [0, "[OK] #{shown}: synchronization complete\n", ""], wt("sync", dir: moved)
  end

  # ICH-732: a pair in recovery, then `git worktree move`. The marker names the pair of the old path:
  # D14 does not register the worktree at its new path, only `wt attach` does.
  def test_a_moved_worktree_whose_pair_needs_recovery_stays_in_recovery
    id = pending_deletion
    dir = File.join(@state, "pairs", id)
    Dir.children(dir).grep(ARCHIVE).each { File.delete(File.join(dir, it)) }
    moved = File.join(sandbox, "moved tree")
    git(@main, "worktree", "move", @tree, moved)

    assert_stays_in_recovery(moved, moved_error(id, @tree, moved), id)
    assert_attached_after_the_move(moved, @tree, id)
  end

  # ICH-732 and decision of the user of 2026-12-19: a healthy pair moved with `git worktree move` is
  # in recovery too. Unison names its archives after the roots: at the new path it would find none and
  # start from scratch with 0 (section 14, E51).
  def test_a_worktree_moved_by_git_stays_in_recovery_until_attach
    id = pending_deletion
    moved = File.join(sandbox, "moved tree")
    git(@main, "worktree", "move", @tree, moved)

    assert_stays_in_recovery(moved, moved_error(id, @tree, moved), id)
    assert_attached_after_the_move(moved, @tree, id)
  end

  # ICH-732: the hub moves with the worktree inside it (the layout .claude/worktrees/). Git lists the
  # worktree at its new path once repaired, or at once with --relative-paths.
  def assert_recovery_inside_a_moved_hub(*options)
    git(@main, "worktree", "remove", "--force", @tree)
    inner = add_worktree(@main, File.join(@main, ".claude", "worktrees", "inner"), "--detach", *options)
    id = pending_deletion(inner)
    hub = File.join(sandbox, "moved hub")
    File.rename(@main, hub)
    moved = File.join(hub, ".claude", "worktrees", "inner")
    git(hub, "worktree", "repair", moved) if options.empty?
    @main = hub
    @state = File.join(hub, ".git", "unison")

    shown = ".claude/worktrees/inner"

    assert_stays_in_recovery(moved, moved_error(id, inner, moved, shown), id)
    assert_attached_after_the_move(moved, inner, id, shown)
  end

  def test_a_worktree_inside_a_moved_hub_stays_in_recovery
    assert_recovery_inside_a_moved_hub
  end

  def test_a_worktree_with_relative_paths_inside_a_moved_hub_stays_in_recovery
    assert_recovery_inside_a_moved_hub("--relative-paths")
  end

  # ICH-732: a marker that is not the one wt wrote (here without its line break) is no new instance either.
  def test_a_worktree_whose_marker_is_not_the_one_wt_wrote_stays_in_recovery
    id = pending_deletion
    File.write(marker, id)
    error = "[ERROR] #{@tree}: pair #{id} (#{@tree}): the marker of its worktree is not the one wt wrote; recovery needed, " \
            "nothing was synchronized; 'wt attach #{Shellwords.escape(@tree)}' #{UNION}\n"

    assert_stays_in_recovery(@tree, error, id)
    code, out, err = attach

    assert_equal [0, ""], [code, err]
    new = registered(out)

    assert_equal "[DELETED] #{@tree}: pair #{id} deleted (replaced by a new registration)", out.lines(chomp: true).first
    assert_equal [[new], [new]], [registry.map { it["id"] }, pair_dirs]
  end

  # A marker that holds no id names no pair to keep or to delete: the worktree stays in recovery,
  # and `wt attach` replaces only the generation of its path.
  def test_a_worktree_whose_marker_names_no_pair_stays_in_recovery
    id = pending_deletion
    File.write(marker, "not an id\n")
    error = "[ERROR] #{@tree}: the marker of the worktree names no pair; recovery needed, nothing was synchronized; " \
            "'wt attach #{Shellwords.escape(@tree)}' #{UNION}\n"

    assert_stays_in_recovery(@tree, error, id)
    code, out, err = attach

    assert_equal [0, ""], [code, err]
    new = registered(out)

    assert_equal "[DELETED] #{@tree}: pair #{id} deleted (replaced by a new registration)", out.lines(chomp: true).first
    assert_equal [[new], [new]], [registry.map { it["id"] }, pair_dirs]
  end

  # The hostile environment of CLAUDE.md: a new path that is not valid UTF-8, no locale, and the
  # GIT_DIR of another repository, as a hook inherits it.
  def test_a_worktree_moved_to_a_path_that_is_not_utf8_stays_in_recovery_without_a_locale
    id = pending_deletion
    moved = File.join(sandbox.b, "caf\xE9 moved".b)
    git(@main, "worktree", "move", @tree, moved)
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)

    code, out, err = wt("sync", "--all", dir: @main, env: {"LC_ALL" => "C", "GIT_DIR" => File.join(other, ".git")})

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_includes out.b, "[ERROR] #{moved}: pair #{id} (#{@tree}): its worktree moved to #{moved} since the last".b
    refute_path_exists File.join(moved, "memory/gone.md")
    assert_includes pair_dirs, id
  end

  # T17: the checks of `wt sync`, before any write.
  def test_a_path_tracked_in_the_branch_of_the_worktree_is_refused
    write_file(@main, "memory/a.md", "a\n")
    branch = add_worktree(@main, File.join(sandbox, "branch"), "-b", "feature")
    write_file(branch, "memory/x.md", "x\n")
    git(branch, "add", "-f", "--", "memory/x.md")
    git(branch, "commit", "-q", "-m", "track a shared path")

    code, out, err = attach(dir: branch)

    assert_equal [20, ""], [code, out]
    assert_equal ["wt: invalid paths in the allowlist:", "  memory: contains files tracked by Git in #{branch}"],
      err.lines(chomp: true)
    assert_equal [[], []], registrations
    refute_path_exists marker(branch)
    refute_path_exists File.join(branch, "memory/a.md")
  end

  # The refusal is the last result of a pair that exists, as for `wt sync`.
  def test_a_git_repository_inside_a_shared_path_is_refused
    write_file(@main, "memory/a.md", "a\n")
    nested = File.join(@tree, "memory/tool")
    git(sandbox, "init", "-q", nested)
    refusal = "wt: #{@tree}: memory/tool/.git is a Git repository inside a shared path; wt does not synchronize it\n"

    assert_equal [20, "", refusal], attach
    assert_equal [[], []], registrations
    refute_path_exists File.join(@tree, "memory/a.md")

    FileUtils.rm_rf(nested)
    attach
    id = pair_id
    git(sandbox, "init", "-q", nested)

    assert_equal [20, "", refusal], attach
    assert_equal [[id], [id], id], [registry.map { it["id"] }, pair_dirs, pair_id]
    assert_equal ["error", 20], results.fetch(id).values_at("outcome", "code")
  end

  def test_a_held_lock_stops_after_the_timeout_without_any_registration
    File.write(File.join(@state, "config.yml"),
      "version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nlock_timeout_seconds: 0\n")
    write_file(@main, "memory/a.md", "a\n")
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      code, out, err = attach

      assert_equal [11, ""], [code, out]
      assert_includes err, "another wt process holds the lock"
    end
    assert_equal [[], []], registrations
    refute_path_exists File.join(@tree, "memory")
  end

  # A PATH where `wt` is exe/wt of this checkout, for the commands that wt prints.
  def path_with_wt
    bin = FileUtils.mkdir_p(File.join(sandbox, "bin")).first
    File.write(File.join(bin, "wt"), "#!/bin/sh\nexec #{Shellwords.join(wt_command)} \"$@\"\n")
    File.chmod(0o755, File.join(bin, "wt"))
    [bin, clean_env.fetch("PATH")].join(File::PATH_SEPARATOR)
  end

  # The commands that wt prints give the path back to a shell as it is: with spaces, not ASCII, and
  # not valid UTF-8 (\xFF is never UTF-8).
  def test_the_printed_commands_attach_the_worktree_when_a_shell_runs_them
    write_file(@main, "memory/a.md", "a\n")
    trees = ["with two spaces", "università è", "w\xFFrk"].map { add_worktree(@main, File.join(sandbox, it), "--detach") }
    trees.each { write_file(it, "memory/mine.md", "mine\n") }
    env = {"PATH" => path_with_wt}

    code, out, = wt("sync", "--all", dir: @main)
    actions = out.b.lines(chomp: true).filter_map { it.delete_prefix("  action: ".b) if it.start_with?("  action: ".b) }

    assert_equal [10, 3], [code, actions.size], out
    actions.each { assert_equal 0, run_clean("/bin/sh", "-c", it, dir: @main, env:).first, it }
    old = trees.map { pair_id(it) }

    old.each do |id|
      dir = File.join(@state, "pairs", id)
      Dir.children(dir).grep(ARCHIVE).each { File.delete(File.join(dir, it)) }
    end
    code, out, = wt("sync", "--all", dir: @main)
    commands = out.b.scan(/'(wt attach [^\n]+?)' starts a new base/).flatten

    assert_equal [20, 3], [code, commands.size], out
    commands.each do |command|
      code, out, = run_clean("/bin/sh", "-c", command, dir: @main, env:)

      assert_equal 0, code, command
      assert_includes out.b, "[REGISTERED] ".b
    end
    trees.zip(old).each do |tree, id|
      refute_equal id, pair_id(tree), tree
      assert_equal "a\n", read(tree, "memory/a.md")
    end
    assert_equal "mine\n", read(@main, "memory/mine.md")
  end

  # Git sets GIT_DIR for a hook or an alias: wt attaches the worktree of the current directory, or
  # the one named, in the repository of the current directory.
  def test_inherited_git_variables_do_not_change_the_worktree_to_attach
    write_file(@main, "memory/a.md", "a\n")
    second = add_worktree(@main, File.join(sandbox, "second"), "--detach")
    other = File.join(sandbox, "other")
    git(sandbox, "init", "-q", "-b", "main", other)
    before = snapshot(other)

    code, out, err = attach(@tree, dir: @main, env: {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})

    assert_equal [0, ""], [code, err]
    registered(out)
    code, out, err = attach(dir: second, env: {"GIT_DIR" => File.dirname(marker)})

    assert_equal [0, ""], [code, err]
    registered(out, second)
    assert_equal ["a\n", "a\n"], [read(@tree, "memory/a.md"), read(second, "memory/a.md")]
    assert_equal before, snapshot(other)
  end

  # The hostile shapes of HostilePaths: wt attach either works or refuses with one line and 20.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_attach_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      write_file(hostile.main, "memory/a.md", "a\n")
      @state = File.join(hostile.main, ".git", "unison")
      before = snapshot(@state)

      code, out, err = wt_in(hostile, "attach")

      refute_match BACKTRACE, err
      refusal = hostile.refusal || hostile.unison_refusal
      if hostile.dir == hostile.main
        assert_equal [0, "", MAIN], [code, out, err]
        assert_equal before, snapshot(@state)
      elsif refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(refusal)}.*\n\z/, err)
        assert_equal [[], []], registrations
      else
        assert_equal [0, ""], [code, err]
        assert_includes out.b, "[REGISTERED] #{hostile.dir}: new pair #{pair_id(hostile.dir)}\n".b
        assert_equal "a\n", read(hostile.dir, "memory/a.md")
        # The path as an argument, in bytes from the command line.
        assert_equal [0, "[OK] #{hostile.dir}: synchronization complete\n".b, ""],
          wt("attach", hostile.dir.b, dir: hostile.main).then { |c, o, e| [c, o.b, e] }
      end
    end
  end

  def test_help_and_usage_errors
    assert_match(/^  attach \[<path>\] +Register a linked worktree/, wt("help", dir: @main)[1])
    [%w[help attach], %w[attach --help], %w[attach -h]].each do |args|
      code, out, err = wt(*args, dir: @tree)

      assert_equal [0, ""], [code, err], args.join(" ")
      assert_equal USAGE, out.lines(chomp: true).first
      assert_includes out, "In the main worktree it does nothing."
    end
    code, out, err = attach("--json")

    assert_equal [64, ""], [code, out]
    assert_equal ["wt: invalid option: --json", USAGE, "Run 'wt help' for more information."], err.lines(chomp: true)
    code, out, err = attach(@tree, @main)

    assert_equal [64, ""], [code, out]
    assert_equal ["wt: unexpected argument '#{@main}'", USAGE, "Run 'wt help' for more information."], err.lines(chomp: true)
    assert_equal [[], []], registrations
  end
end
