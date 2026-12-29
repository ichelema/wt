# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# A path that leaves the shared paths and comes back (ICH-803; WT_PLAN.md, sections 4 and 14, E59 and
# E64), with real Git worktrees and the real Unison: its first synchronization deletes nothing. The
# configuration changes by hand here, and wt init reads it; test/integration/track_test.rb runs the
# same sequence with wt track and wt untrack.
class ReturningPathsTest < Minitest::Test
  include GitSandbox
  include WtCommand

  LINES = (1..9).map { "l#{it}\n" }.freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
    @away = File.join(sandbox, "away")
    Dir.mkdir(@away)
  end

  # The shared paths of config.yml, written by hand, as wt init then reads them.
  def share(*paths, init: true)
    file = File.join(@state, "config.yml")
    File.write(file, YAML.dump(YAML.safe_load_file(file).merge("paths" => paths)))
    assert_equal 0, wt("init", dir: @main).first if init
  end

  def sync(*args, dir: @main, code: 0)
    status, out, err = wt("sync", *args, dir:)

    assert_equal code, status, out + err
    out + err
  end

  def hub(relative, content) = write_file(@main, relative, content)

  def tree(relative, content, root: @tree) = write_file(root, relative, content)

  # Deletes +relative+ under +root+: the test keeps it aside.
  def gone(root, relative) = File.rename(File.join(root, relative), File.join(@away, Dir.children(@away).size.to_s))

  # The files under docs in each replica, {path => content}.
  def docs(*roots) = (roots.empty? ? [@main, @tree] : roots).map { |root| Dir.glob("docs/**/*", base: root).select { File.file?(File.join(root, it)) }.sort.to_h { [it, File.read(File.join(root, it))] } }

  def registry = JSON.parse(File.read(File.join(@state, "state", "pairs.json")))["pairs"]

  # docs shared with the tree, then out of the shared paths.
  def untracked(*names)
    names.each { hub(it, LINES.join) }
    share("memory", "docs")
    sync
    share("memory")
  end

  def test_a_file_deleted_meanwhile_comes_back_and_the_changes_go_on
    hub("memory/gone.md", "m\n")
    hub("memory/stay.md", "m\n")
    untracked("docs/same.md", "docs/tree.md", "docs/hub.md", "docs/deep/in.md", "docs/changed.md", "docs/both.md", "docs/clash.md")
    gone(@tree, "docs/tree.md")
    gone(@main, "docs/hub.md")
    gone(@tree, "docs/deep")
    gone(@tree, "memory/gone.md")
    tree("docs/changed.md", "tree\n")
    hub("docs/both.md", ["hub\n", *LINES.drop(1)].join)
    tree("docs/both.md", [*LINES.take(8), "tree\n"].join)
    hub("docs/clash.md", ["hub\n", *LINES.drop(1)].join)
    tree("docs/clash.md", ["tree\n", *LINES.drop(1)].join)
    tree("docs/new.md", "new\n")
    share("memory", "docs")

    assert_match(/\[CONFLICT\] .*: docs\/clash.md \(merge conflict\)/, sync(code: 10))
    main, other = docs
    both = ["hub\n", *LINES[1..7], "tree\n"].join
    expected = {"docs/same.md" => LINES.join, "docs/tree.md" => LINES.join, "docs/hub.md" => LINES.join, "docs/deep/in.md" => LINES.join,
                "docs/changed.md" => "tree\n", "docs/both.md" => both, "docs/new.md" => "new\n"}

    assert_equal expected, main.except("docs/clash.md")
    assert_equal expected, other.except("docs/clash.md")
    # The path that stayed shared lost its file in the hub as always, and so does docs from now on.
    refute_path_exists File.join(@main, "memory/gone.md")
    gone(@tree, "docs/same.md")
    sync(code: 10)

    refute_path_exists File.join(@main, "docs/same.md")
    assert_includes wt("log", dir: @main)[1], "  created: docs/tree.md\n"
  end

  # confirmbigdel stopped this one: the whole directory was deleted (section 14, E59 d).
  def test_a_directory_deleted_meanwhile_comes_back_in_every_worktree
    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    untracked("docs/a.md", "docs/b/c.md")
    gone(@tree, "docs")
    gone(@main, "docs/b")
    share("memory", "docs")
    sync

    assert_equal [{"docs/a.md" => LINES.join, "docs/b/c.md" => LINES.join}] * 3, docs(@main, @tree, other)
  end

  # Only the pair of @tree runs while docs is out: the other pair loses its base for docs all the same.
  def test_the_pair_that_did_not_run_meanwhile
    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    hub("docs/a.md", "a\n")
    hub("docs/b.md", "b\n")
    share("memory", "docs")
    sync
    share("memory", init: false)
    sync(dir: @tree)
    gone(other, "docs/a.md")
    share("memory", "docs", init: false)
    sync

    assert_equal [{"docs/a.md" => "a\n", "docs/b.md" => "b\n"}] * 3, docs(@main, @tree, other)
  end

  # wt init alone saw the configuration without docs: no synchronization ran in between.
  def test_wt_init_is_enough_to_see_the_path_leave
    untracked("docs/a.md")

    assert_equal [["memory"]], registry.map { it["paths"] }
    gone(@tree, "docs/a.md")
    share("memory", "docs", init: false)
    sync

    assert_equal [{"docs/a.md" => LINES.join}] * 2, docs
    assert_equal [%w[memory docs]], registry.map { it["paths"] }
  end

  # A registry that wt cannot read stops every synchronization, and not wt init.
  def test_wt_init_with_a_registry_that_is_not_valid
    untracked("docs/a.md")
    File.write(File.join(@state, "state", "pairs.json"), "{")
    share("memory", "docs")

    assert_includes sync(code: 20), "invalid registry"
  end

  # Every command that synchronizes limits the bases of every pair, whatever pair it runs.
  def test_every_command_that_synchronizes_sees_the_path_leave
    other = add_worktree(@main, File.join(sandbox, "other"), "--detach")
    hub("docs/a.md", "a\n")
    hub("memory/c.md", "c\n")
    share("memory", "docs")
    sync
    hub("memory/c.md", "hub\n")
    tree("memory/c.md", "tree\n")
    sync(code: 10)
    wt("resolve", "memory/c.md", "--manual", dir: @tree)
    event = ->(name) { JSON.generate("session_id" => "s", "hook_event_name" => name, "cwd" => @main) }
    {
      "resolve" => -> { wt("resolve", "memory/c.md", "--root", dir: @tree) },
      "sync" => -> { wt("sync", dir: @tree) },
      "session-start" => -> { wt_hook("session-start", event["SessionStart"], dir: @main) },
      "stop" => -> { wt_hook("stop", event["Stop"], dir: @main) },
      "attach" => -> { wt("attach", @tree, dir: @main) },
      "remove" => -> { wt("remove", other, dir: @main) }
    }.each do |name, command|
      assert_equal [%w[memory docs]], registry.map { it["paths"] }.uniq, name
      share("memory", init: false)

      assert_equal 0, command.call.first, name
      assert_equal [["memory"]], registry.map { it["paths"] }.uniq, name
      share("memory", "docs", init: false)
      sync
    end
  end

  # The files of a pair of an earlier wt have a base, and no list: the first synchronization writes it.
  def test_a_pair_of_an_earlier_wt
    hub("docs/a.md", "a\n")
    hub("docs/b.md", "b\n")
    share("memory", "docs")
    sync
    data = JSON.parse(File.read(File.join(@state, "state", "pairs.json")))
    data["pairs"].each { it.delete("paths") }
    File.write(File.join(@state, "state", "pairs.json"), JSON.generate(data))
    gone(@tree, "docs/a.md")
    sync

    assert_equal [{"docs/b.md" => "b\n"}] * 2, docs
    share("memory")
    gone(@tree, "docs/b.md")
    share("memory", "docs")
    sync

    assert_equal [{"docs/b.md" => "b\n"}] * 2, docs
  end

  # Decision of the user of 2026-12-13: a replica that lost every shared path, as after `git clean
  # -fdx`, deletes nothing in the hub. A new path, which only the hub holds, does not change that.
  def test_a_worktree_without_any_shared_file_still_stops_the_synchronization
    hub("CLAUDE.md", "c\n")
    hub("handoff.md", "h\n")
    share("CLAUDE.md", "handoff.md")
    sync
    hub("docs/a.md", "a\n")
    share("CLAUDE.md", "handoff.md", "docs")
    gone(@tree, "CLAUDE.md")
    gone(@tree, "handoff.md")

    2.times { assert_includes sync(code: 20), "confirmbigdel" }

    assert_equal ["c\n", "h\n"], %w[CLAUDE.md handoff.md].map { File.read(File.join(@main, it)) }
    tree("CLAUDE.md", "c\n")
    sync

    assert_equal [{"docs/a.md" => "a\n"}] * 2, docs
    refute_path_exists File.join(@main, "handoff.md")
  end

  # memory/sub never left: a deletion there goes on when memory, which contains it, takes its place.
  def test_a_path_inside_the_new_one_keeps_its_deletions
    hub("memory/sub/old.md", "old\n")
    hub("memory/sub/keep.md", "keep\n")
    hub("memory/top.md", "top\n")
    share("memory/sub")
    sync
    gone(@tree, "memory/sub/old.md")
    share("memory")
    sync

    refute_path_exists File.join(@main, "memory/sub/old.md")
    assert_equal %w[sub sub/keep.md top.md], Dir.glob("**/*", base: File.join(@tree, "memory")).sort
  end

  # A directory that became a file, or the other way round, would take the files of the hub with it.
  def test_a_directory_that_became_a_file_stops_its_path_alone
    untracked("docs/sub/s.md", "docs/f.md", "docs/a.md")
    hub("notes/n.md", "n\n")
    gone(@tree, "docs/sub")
    tree("docs/sub", "a file\n")
    gone(@main, "docs/f.md")
    hub("docs/f.md/in.md", "in\n")
    gone(@tree, "docs/a.md")
    hub("memory/m.md", "m\n")
    share("memory", "docs", "notes")
    simulated = sync("--dry-run", code: 20)
    out = sync(code: 20)

    assert_equal out.lines.grep(/ERROR|CONFLICT/), simulated.lines.grep(/ERROR|CONFLICT/)

    assert_match(/\[ERROR\] #{Regexp.escape(@tree)}: docs: docs\/f\.md, docs\/sub: a directory in one worktree/, out)
    assert_equal [LINES.join, "in\n"], ["docs/sub/s.md", "docs/f.md/in.md"].map { File.read(File.join(@main, it)) }
    assert_equal ["m\n", "n\n"], ["memory/m.md", "notes/n.md"].map { File.read(File.join(@tree, it)) }
    gone(@tree, "docs/sub")
    gone(@tree, "docs/f.md")
    sync

    assert_equal docs(@main), docs(@tree)
    assert_equal %w[docs/a.md docs/f.md/in.md docs/sub/s.md], docs(@main).first.keys
  end

  # What Unison cannot read stops the path that comes back, and not the others; a conflict that was open
  # there stays open.
  def test_a_path_that_wt_cannot_read_stops_alone
    hub("docs/clash.md", LINES.join)
    hub("docs/a.md", "a\n")
    share("memory", "docs")
    sync
    hub("docs/clash.md", "hub\n")
    tree("docs/clash.md", "tree\n")
    sync(code: 10)
    share("memory")
    sync
    gone(@tree, "docs/a.md")
    File.chmod(0, File.join(@tree, "docs"))
    share("memory", "docs", init: false)
    hub("memory/m.md", "m\n")
    # wt itself reads the replicas first: with the whole directory closed no pair runs.
    File.chmod(0o755, File.join(@tree, "docs"))
    unison = path_with_fake("unison", <<~SH)
      case " $* " in *" -path memory "*) exec "$REAL" "$@";; esac
      "$REAL" "$@"
      exit 3
    SH
    status, out, err = wt("sync", dir: @main, env: {"PATH" => unison})

    assert_equal 20, status, out + err
    assert_match(/\[ERROR\] #{Regexp.escape(@tree)}: docs: Unison did not finish/, out + err)
    assert_equal "m\n", File.read(File.join(@tree, "memory/m.md"))
    assert_includes wt("conflicts", dir: @main)[1], "docs/clash.md"
    assert_equal [["memory"]], registry.map { it["paths"] }
    sync(code: 10)

    assert_equal "a\n", File.read(File.join(@tree, "docs/a.md"))
  end

  def test_a_simulation_shows_what_comes_back_and_writes_nothing
    untracked("docs/a.md", "docs/b.md")
    gone(@tree, "docs/a.md")
    hub("docs/b.md", "hub\n")
    hub("memory/m.md", "m\n")
    tree("memory/t.md", "t\n")
    share("memory", "docs")
    before = snapshot(@state).except(".")
    out = sync("--dry-run")

    assert_match(/\[PENDING\] .*: create docs\/a\.md$/, out)
    refute_includes out, "delete"
    assert_includes out, "memory/m.md"
    code, status, = wt("status", dir: @main)

    assert_equal 0, code
    assert_includes status, "docs/a.md"
    assert_equal before, snapshot(@state).except(".")
  end

  # The simulation compares with the old base too, as the synchronization does: what one side alone changed
  # is a change, and only what both changed is a conflict or a merge (finding 1 of the review of PR #22).
  def test_a_simulation_tells_a_change_of_one_side_from_a_conflict
    untracked("docs/mode.md", "docs/text.md", "docs/gone.md", "docs/dir/s.md", "docs/both.md", "docs/same.md")
    File.chmod(0o755, File.join(@tree, "docs/mode.md"))
    tree("docs/text.md", "tree\n")
    gone(@tree, "docs/gone.md")
    gone(@main, "docs/dir")
    tree("docs/dir/s.md", "changed\n")
    tree("docs/new.md", "new\n")
    [@main, @tree].each { write_file(it, "docs/same.md", "same\n") }
    share("memory", "docs")
    changes = ["create docs/dir", "create docs/gone.md", "create docs/new.md", "update docs/mode.md", "update docs/text.md"]
    pending = ->(out) { out.scan(/\[PENDING\] .*: (.*)$/).flatten.sort }

    assert_equal changes, pending.call(sync("--dry-run"))
    config = File.join(@state, "config.yml")
    File.write(config, File.read(config).sub("auto_merge_text: true", "auto_merge_text: false"))

    assert_equal changes, pending.call(sync("--dry-run"))
    assert_equal 0, wt("status", dir: @main).first
    hub("docs/both.md", "hub\n")
    tree("docs/both.md", "tree\n")
    simulated = sync("--dry-run", code: 10)

    assert_equal changes, pending.call(simulated)
    assert_equal ["docs/both.md"], simulated.scan(/\[CONFLICT\] \S+: (\S+)/).flatten
    File.write(config, File.read(config).sub("auto_merge_text: false", "auto_merge_text: true"))

    assert_equal [*changes, "merge docs/both.md"].sort, pending.call(sync("--dry-run"))
    File.write(config, File.read(config).sub("auto_merge_text: true", "auto_merge_text: false"))

    assert_equal ["docs/both.md"], sync(code: 10).scan(/\[CONFLICT\] \S+: (\S+)/).flatten
    assert_equal docs(@main).first.except("docs/both.md"), docs(@tree).first.except("docs/both.md")
    assert_equal "changed\n", File.read(File.join(@main, "docs/dir/s.md"))
  end

  # Every path is new: there is no path to synchronize with the old base.
  def test_a_list_with_only_new_paths
    hub("memory/m.md", "m\n")
    share("memory")
    sync
    hub("docs/a.md", "a\n")
    share("docs")
    out = sync("--dry-run")

    assert_includes out, "docs"
    sync

    assert_equal [{"docs/a.md" => "a\n"}] * 2, docs
    assert_equal [["docs"]], registry.map { it["paths"] }
  end
end
