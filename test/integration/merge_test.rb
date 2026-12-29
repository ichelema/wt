# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# The merge helper `wt merge-helper` that Unison runs for a file changed on both sides (ICH-740;
# WT_PLAN.md, sections 3, 5 and 14, E42 and E44), with real Git worktrees and the real Unison. Every
# wt runs as WtCommand starts it: without a locale (LC_ALL=C) and with a clean environment.
class MergeTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  CONFLICT_MESSAGE = "wt: unresolved conflict: the conflicting paths were left as they are\n"
  OUTSIDE = "wt: wt merge-helper runs only inside wt sync\n"
  CONFIG = "version: 1\npaths: [CLAUDE.md, handoff.md, memory]\n"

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

  def sync(*args, dir: @tree, env: {}) = wt("sync", *args, dir:, env:)

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def read(dir, relative) = File.binread(File.join(dir, relative))

  def configure(extra) = File.write(File.join(@state, "config.yml"), "#{CONFIG}#{extra}")

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def pair_dir(tree = @tree) = File.join(@state, "pairs", pair_id(tree))

  # The runs of the merge helper left in the state: every command removes them before it ends.
  def merge_runs = Dir.glob(File.join(@state, "pairs", "*", "merge-*"))

  # The files of Unison in a replica: Unison removes them after every merge (E42).
  def unison_files(dir) = Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: dir)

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

  # Nine numbered lines, with the line at every index of +changes+ replaced.
  def lines(changes = {})
    content = (1..9).map { "line #{it}\n" }
    changes.each { |index, text| content[index] = text }
    content.join
  end

  # The hub changes the first line and the worktree the last one: a clean merge.
  def diverge(path, tree = @tree)
    write_file(@main, path, lines(0 => "hub\n"))
    write_file(tree, path, lines(8 => "worktree\n"))
  end

  # +path+ holds +content+, by default the merge of diverge, on both sides.
  def assert_merged(path, content = lines(0 => "hub\n", 8 => "worktree\n"))
    [@main, @tree].each { assert_equal content, read(it, path), "#{path} in #{it}" }
  end

  # Nothing of the run of the helper is left: no run in the state, no file of Unison in a replica.
  def assert_no_leftovers(*dirs)
    assert_empty merge_runs
    (dirs.empty? ? [@main, @tree] : dirs).each { assert_empty unison_files(it), it }
  end

  # The entry of the open conflict of +path+, after a `wt sync` that reported it with +kind+.
  def assert_conflict(out, path, kind, tree = @tree)
    id = conflict_id(path, tree)

    assert_includes out.b, "[CONFLICT] #{tree}: #{path} (#{kind})\n  id: #{id}\n".b
    data = conflict_entries.fetch(id)

    assert_equal kind, data["kind"]
    data
  end

  # The copy that the last snapshot of the entry +data+ keeps for +side+: "base" or "candidate".
  def kept(data, side)
    id = conflict_id(data["path"], data["worktree"])
    File.binread(File.join(conflicts_dir, id, "files", data["snapshots"].last.fetch(side)["sha256"]))
  end

  # T07
  def test_t07_changes_on_distinct_lines_of_a_markdown_file_merge
    synchronized("memory/a.md" => lines, "CLAUDE.md" => lines)
    diverge("memory/a.md")
    diverge("CLAUDE.md")

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_merged("memory/a.md")
    assert_merged("CLAUDE.md")
    assert_no_leftovers
    assert_empty conflict_entries
    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], sync, "the merge reached both sides"
  end

  # T10: three worktrees whose bases are three versions of the hub, after more updates of the hub.
  # A merge on a wrong base would undo a change of the hub or of another worktree.
  def test_t10_three_worktrees_with_different_bases_lose_no_change
    content = (1..20).map { "line #{it}\n" }
    file = ->(changes) { content.each_with_index.map { |line, index| changes.fetch(index, line) }.join }
    trees = %w[one two three].map { tree(it) }
    hub = {}
    trees.each_with_index do |tree, index|
      hub[index * 2] = "hub #{index}\n"
      write_file(@main, "memory/a.md", file.call(hub))
      assert_equal 0, sync(dir: tree).first
    end
    hub[6] = "hub 3\n"
    write_file(@main, "memory/a.md", file.call(hub))
    edits = {}
    trees.each_with_index do |tree, index|
      write_file(tree, "memory/a.md", file.call(hub.slice(*(0..(index * 2)).step(2)).merge(10 + (index * 4) => "tree #{index}\n")))
      edits[10 + (index * 4)] = "tree #{index}\n"
    end

    trees.each do |tree|
      code, out, err = sync(dir: tree)

      assert_equal [0, "[OK] #{tree}: synchronization complete\n", ""], [code, out, err]
    end
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 0, code, out
    expected = file.call(hub.merge(edits))
    [@main, *trees].each { assert_equal expected, read(it, "memory/a.md"), it }
    assert_no_leftovers(@main, *trees)
  end

  # T25: a binary file changed on both sides gets no textual merge.
  def test_t25_a_binary_file_or_a_file_that_is_not_utf8_is_not_merged
    synchronized("memory/b.bin" => "\0\1base\n#{lines}", "memory/latin.txt" => "caf\xE9\n#{lines}".b)
    write_file(@main, "memory/b.bin", "\0\1base\n#{lines(0 => "hub\n")}")
    write_file(@tree, "memory/b.bin", "\0\1base\n#{lines(8 => "worktree\n")}")
    write_file(@main, "memory/latin.txt", "caf\xE9\n#{lines(0 => "hub\n")}".b)
    write_file(@tree, "memory/latin.txt", "caf\xE9\n#{lines(8 => "worktree\n")}".b)
    paths = %w[memory/b.bin memory/latin.txt]
    before = [@main, @tree].map { |dir| paths.map { read(dir, it) } }

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    paths.each do |path|
      data = assert_conflict(out, path, "not a text file")

      assert_equal({"available" => true}, data["base"])
      refute data["snapshots"].last.key?("candidate")
    end
    assert_equal before, [@main, @tree].map { |dir| paths.map { read(dir, it) } }
    assert_no_leftovers
  end

  # T25: a link is not a file for the merge. Unison never calls the helper for it: a link against a
  # file stays a conflict, both sides as they were.
  def test_t25_a_symbolic_link_is_never_merged
    synchronized("memory/a.md" => lines, "memory/target.md" => "target\n")
    File.delete(File.join(@tree, "memory/a.md"))
    File.symlink("target.md", File.join(@tree, "memory/a.md"))
    write_file(@main, "memory/a.md", lines(0 => "hub\n"))

    code, out, = sync

    assert_equal 10, code, out
    assert_conflict(out, "memory/a.md", "conflicting updates")
    assert_equal ["target.md", lines(0 => "hub\n")], [File.readlink(File.join(@tree, "memory/a.md")), read(@main, "memory/a.md")]
    assert_no_leftovers
  end

  # T31 on a name that ends with a carriage return: Unison prints it byte for byte, and only the line
  # feed ends its record, so the failed path is the path of the record of the helper.
  def test_a_conflict_on_a_name_that_ends_with_a_carriage_return_is_10_with_its_entry
    name = "memory/n\r"
    synchronized(name => lines, "memory/keep.md" => "keep\n")
    write_file(@main, name, lines(4 => "hub\n"))
    write_file(@tree, name, lines(4 => "worktree\n"))

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    data = assert_conflict(out, name, "merge conflict")

    assert_equal name.b, data["path"].b
    assert_equal lines, kept(data, "base")
    assert_equal [lines(4 => "hub\n"), lines(4 => "worktree\n")], [read(@main, name), read(@tree, name)]
    assert_no_leftovers
  end

  # The names of 234 and 235 bytes below need NAME_MAX 255 or more: the merge of the first one too.
  def long_names?(dir = sandbox) = IO.popen(["getconf", "NAME_MAX", dir], &:read).to_i >= 255

  # E45: Unison writes .unison.mergenewarch-<name> next to the file, 21 bytes more than its name. The
  # merge takes names up to 234 bytes (decision of the user of 2026-12-15): a longer name changed on
  # both sides gets no merge and is a normal conflict, with its entry, in the simulation too.
  def test_a_name_longer_than_234_bytes_gets_no_merge_and_is_a_conflict
    skip "NAME_MAX of the sandbox is below 255" unless long_names?

    fits = "memory/#{"m" * 234}"
    long = "memory/#{"n" * 235}"
    synchronized(fits => lines, long => lines)
    diverge(fits)
    diverge(long)

    code, out, err = sync("--dry-run")

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_equal ["[CONFLICT] #{@tree}: #{long} (contents changed on both sides)", "[PENDING] #{@tree}: merge #{fits}"],
      out.lines(chomp: true).sort
    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_merged(fits)
    data = assert_conflict(out, long, "contents changed on both sides")

    refute data["snapshots"].last.key?("candidate")
    refute_includes out, "[ERROR]"
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, long), read(@tree, long)]
    assert_no_leftovers
  end

  # Without a base too: the union of wt attach, with a version of its own in the worktree, is a
  # conflict with its entry, never 20 (criterion of ICH-740).
  def test_a_long_name_in_the_union_of_wt_attach_is_a_conflict
    skip "NAME_MAX of the sandbox is below 255" unless long_names?

    long = "memory/#{"n" * 235}"
    third = tree("third")
    write_file(@main, long, lines(0 => "hub\n"))
    write_file(third, long, lines(8 => "worktree\n"))

    code, out, err = wt("attach", dir: third)

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    refute assert_conflict(out, long, "contents changed on both sides", third)["snapshots"].last.key?("candidate")
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, long), read(third, long)]
    assert_no_leftovers(@main, third)
  end

  # T31: Unison exits with 2 for both: only the record of the helper makes a failed path a conflict.
  def test_t31_a_true_conflict_is_10_and_an_error_of_transfer_is_20
    synchronized("memory/a.md" => lines, "memory/sub/keep.md" => "keep\n")
    write_file(@main, "memory/a.md", lines(4 => "hub\n"))
    write_file(@tree, "memory/a.md", lines(4 => "worktree\n"))

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    data = assert_conflict(out, "memory/a.md", "merge conflict")

    assert_equal [lines(4 => "hub\n"), lines(4 => "worktree\n")], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_equal({"available" => true}, data["base"])
    assert_equal lines, kept(data, "base")
    assert_includes kept(data, "candidate"), "<<<<<<< hub\nhub\n||||||| base\nline 5\n=======\nworktree\n>>>>>>> worktree\n"

    File.chmod(0o555, File.join(@tree, "memory/sub"))
    write_file(@main, "memory/sub/new.md", "new\n")

    code, out, err = sync

    assert_equal [20, "wt: synchronization failed\n"], [code, err], out
    error = out.lines(chomp: true).grep(/\A\[ERROR\] /)

    assert_equal 1, error.size, out
    assert error.first.start_with?("[ERROR] #{@tree}: memory/sub/new.md: "), out
    refute_includes error.first, "merge"
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (merge conflict)\n"
    refute_path_exists File.join(@tree, "memory/sub/new.md")
    assert_equal [conflict_id("memory/a.md")], conflict_entries.keys
    assert_no_leftovers
  end

  # T32
  def test_t32_a_json_file_in_a_subdirectory_and_a_file_without_extension_merge
    json = ->(changes) { %({\n#{(1..9).map { |n| %(  "k#{n}": #{changes.fetch(n, n)},) }.join("\n")}\n  "end": true\n}\n) }
    synchronized("memory/sub/config.json" => json.call({}), "memory/NOTES" => lines)
    write_file(@main, "memory/sub/config.json", json.call(1 => 10))
    write_file(@tree, "memory/sub/config.json", json.call(9 => 90))
    diverge("memory/NOTES")

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_merged("memory/sub/config.json", json.call(1 => 10, 9 => 90))
    assert_equal({"k1" => 10, "k9" => 90}, JSON.parse(read(@main, "memory/sub/config.json")).slice("k1", "k9"))
    assert_merged("memory/NOTES")
    assert_no_leftovers
  end

  # T33: a clean merge by lines whose result does not parse publishes nothing. The JSON gets a
  # trailing comma; in the YAML the hub gives a value to "a" and the worktree a mapping below it.
  def test_t33_a_merge_that_breaks_json_or_yaml_is_a_conflict_with_the_candidate
    synchronized("memory/c.json" => "[\n1,\n\n\n2\n]\n", "memory/c.yml" => "a:\n\n\nb: 2\n")
    write_file(@main, "memory/c.json", "[\n1\n\n\n]\n")
    write_file(@tree, "memory/c.json", "[\n1,\n\n9,\n\n2\n]\n")
    write_file(@main, "memory/c.yml", "a: 1\n\n\nb: 2\n")
    write_file(@tree, "memory/c.yml", "a:\n\n  x: 1\n\nb: 2\n")

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    json = assert_conflict(out, "memory/c.json", "invalid JSON after merge")
    yaml = assert_conflict(out, "memory/c.yml", "invalid YAML after merge")

    assert_equal ["[\n1\n\n9,\n\n]\n", "[\n1,\n\n\n2\n]\n"], [kept(json, "candidate"), kept(json, "base")]
    assert_equal ["a: 1\n\n  x: 1\n\nb: 2\n", "a:\n\n\nb: 2\n"], [kept(yaml, "candidate"), kept(yaml, "base")]
    assert_equal ["[\n1\n\n\n]\n", "[\n1,\n\n9,\n\n2\n]\n"], [read(@main, "memory/c.json"), read(@tree, "memory/c.json")]
    assert_equal ["a: 1\n\n\nb: 2\n", "a:\n\n  x: 1\n\nb: 2\n"], [read(@main, "memory/c.yml"), read(@tree, "memory/c.yml")]
    assert_no_leftovers
  end

  # Decision of the user of 2026-12-14: a .json with comments does not load in any version, and is
  # merged as text.
  def test_a_json_file_with_comments_is_merged_as_text
    commented = ->(changes) { "// settings\n{\n#{(1..9).map { |n| %(  "k#{n}": #{changes.fetch(n, n)},) }.join("\n")}\n}\n" }
    synchronized("memory/c.json" => commented.call({}))
    write_file(@main, "memory/c.json", commented.call(1 => 10))
    write_file(@tree, "memory/c.json", commented.call(9 => 90))

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_merged("memory/c.json", commented.call(1 => 10, 9 => 90))
  end

  # Decision of the user of 2026-12-15: a date does not turn the check off, as a safe load would.
  # Valid YAML whose values the loader of a binary cannot build: it merges, and never stops the helper
  # (decisions of the user of 2026-12-26 and 2026-12-29, ICH-842).
  def test_yaml_that_a_loader_cannot_build_is_merged
    ["id: 99999999999999999999999999", "x: !ruby/object:Object {}", "x: !!set {a, b}", "x: !!omap [a: 1]", "x: *unknown", "x: !!float y",
      "x: 2026-13-45", "? [a, b]\n: 1"].each_with_index do |special, index|
      path = "memory/c#{index}.yml"
      synchronized(path => "#{special}\na: 1\n\n\nb: 2\n")
      write_file(@main, path, "#{special}\na: hub\n\n\nb: 2\n")
      write_file(@tree, path, "#{special}\na: 1\n\n\nb: worktree\n")

      code, out, err = sync

      assert_equal [0, ""], [code, err], "#{special}\n#{out}"
      assert_equal ["#{special}\na: hub\n\n\nb: worktree\n"] * 2, [@main, @tree].map { read(it, path) }
    end
  end

  # An update of wt may replace its file while Unison runs: the helper is still the program of this wt.
  def test_a_binary_replaced_during_the_synchronization_still_merges
    skip "only for a binary: Ruby has read the whole wt at its start" unless Native::BINARY
    synchronized("memory/a.md" => lines)
    diverge("memory/a.md")
    copy = File.join(sandbox, "wt")
    bin = File.join(sandbox, "bin")
    FileUtils.cp(wt_command.first, copy)
    Dir.mkdir(bin)
    File.write(File.join(bin, "unison"), "#!/bin/sh\nrm -f '#{copy}'\nexec '#{find_program("unison")}' \"$@\"\n", perm: 0o755)

    code, out, err = run_clean(copy, "sync", dir: @tree, env: {"PATH" => "#{bin}:#{clean_env.fetch("PATH")}"})

    assert_equal [0, ""], [code, err], out
    refute_path_exists copy
    assert_equal [lines(0 => "hub\n", 8 => "worktree\n")] * 2, [@main, @tree].map { read(it, "memory/a.md") }
  end

  def test_a_yaml_file_with_a_date_keeps_the_check
    synchronized("memory/c.yaml" => "day: 2026-12-15\na:\n\n\nb: 2\n")
    write_file(@main, "memory/c.yaml", "day: 2026-12-15\na: 1\n\n\nb: 2\n")
    write_file(@tree, "memory/c.yaml", "day: 2026-12-15\na:\n\n  x: 1\n\nb: 2\n")

    code, out, = sync

    assert_equal 10, code, out
    assert_conflict(out, "memory/c.yaml", "invalid YAML after merge")
    assert_equal "day: 2026-12-15\na: 1\n\n\nb: 2\n", read(@main, "memory/c.yaml")
  end

  # Without a base nothing is merged, even on distinct lines: a new file on both sides after the
  # first synchronization (add/add).
  def test_a_file_added_on_both_sides_has_no_common_base
    synchronized("memory/keep.md" => "keep\n")
    diverge("memory/a.md")

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    data = assert_conflict(out, "memory/a.md", "no common base")

    assert_equal({"available" => false}, data["base"])
    refute data["snapshots"].last.key?("candidate")
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_no_leftovers
  end

  # The backups of the pair hold the base (backupcurrent): without them Unison has no base.
  def test_a_pair_whose_backups_were_deleted_has_no_common_base
    synchronized("memory/a.md" => lines)
    FileUtils.rm_rf(Dir.glob(File.join(pair_dir, "backup", "*"), File::FNM_DOTMATCH).reject { it.end_with?("/.", "/..") })
    diverge("memory/a.md")

    code, out, = sync

    assert_equal 10, code, out
    assert_equal({"available" => false}, assert_conflict(out, "memory/a.md", "no common base")["base"])
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_no_leftovers
  end

  # A pair in recovery comes back with `wt attach`, a union with no base (decision of the user of
  # 2026-12-13): a file changed on distinct lines is a conflict, not a merge.
  def test_the_union_of_wt_attach_after_a_recovery_has_no_common_base
    synchronized("memory/a.md" => lines)
    Dir.glob(File.join(pair_dir, "ar*")).each { File.delete(it) }
    diverge("memory/a.md")

    assert_equal 20, sync.first
    code, out, err = wt("attach", dir: @tree)

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_equal({"available" => false}, assert_conflict(out, "memory/a.md", "no common base")["base"])
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_no_leftovers
  end

  # auto_merge_text: false keeps the behaviour before the helper: no run, no merge.
  def test_without_auto_merge_text_a_file_changed_on_both_sides_is_a_conflict
    configure("auto_merge_text: false\n")
    synchronized("memory/a.md" => lines)
    diverge("memory/a.md")

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    data = assert_conflict(out, "memory/a.md", "contents changed on both sides")

    assert_equal({"available" => false}, data["base"])
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    assert_no_leftovers
  end

  # Unison replaces its keywords also inside the values it already put in (E44): the template holds
  # PATH alone, so these names reach the right files and run no command.
  def test_names_with_keywords_of_unison_or_a_command_merge_and_run_nothing
    names = ["memory/NEWS.md", "memory/xPATHx.md", "memory/CURRENT1.md", "memory/a NEW;touch INJECTED;.md",
      "memory/café ñ.md", "memory/caf\xE9.md".b]
    synchronized(names.to_h { [it, lines] })
    names.each { diverge(it) }

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    names.each { assert_merged(it) }
    assert_empty Dir.glob("**/INJECTED", File::FNM_DOTMATCH, base: sandbox)
    assert_no_leftovers
  end

  # The same names in a conflict: the record of the helper reaches the entry of its path.
  def test_names_with_keywords_of_unison_in_a_conflict_keep_their_candidate
    names = ["memory/NEWS.md", "memory/a NEW;touch INJECTED;.md", "memory/caf\xE9.md".b]
    synchronized(names.to_h { [it, lines] })
    names.each do |name|
      write_file(@main, name, lines(4 => "hub\n"))
      write_file(@tree, name, lines(4 => "worktree\n"))
    end

    code, out, = sync

    assert_equal 10, code, out
    names.each do |name|
      data = assert_conflict(out, name.dup.force_encoding(Encoding::UTF_8), "merge conflict")

      assert_includes kept(data, "candidate"), "<<<<<<< hub\nhub\n"
    end
    assert_empty Dir.glob("**/INJECTED", File::FNM_DOTMATCH, base: sandbox)
  end

  # Git variables that a hook inherits reach neither Unison nor git merge-file in the helper.
  def test_inherited_git_variables_do_not_reach_the_helper
    synchronized("memory/a.md" => lines, "memory/b.md" => lines)
    diverge("memory/a.md")
    write_file(@main, "memory/b.md", lines(4 => "hub\n"))
    write_file(@tree, "memory/b.md", lines(4 => "worktree\n"))
    git_dir = File.join(@main, ".git")

    code, out, = sync(env: {"GIT_DIR" => git_dir, "GIT_WORK_TREE" => @main, "GIT_INDEX_FILE" => File.join(git_dir, "index")})

    assert_equal 10, code, out
    assert_merged("memory/a.md")
    assert_includes kept(assert_conflict(out, "memory/b.md", "merge conflict"), "candidate"), "<<<<<<< hub\n"
    assert_empty git(@main, "status", "--porcelain")
  end

  # After a clean merge Unison leaves permissions changed on one side as they were (E44): wt runs
  # Unison once more for the pair.
  def test_permissions_changed_on_one_side_reach_the_other_after_a_merge
    synchronized("memory/a.md" => lines)
    diverge("memory/a.md")
    File.chmod(0o600, File.join(@tree, "memory/a.md"))

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    assert_merged("memory/a.md")
    assert_equal [0o600, 0o600], [@main, @tree].map { File.stat(File.join(it, "memory/a.md")).mode & 0o777 }
    assert_no_leftovers
  end

  def test_permissions_changed_on_both_sides_after_a_merge_are_a_conflict
    synchronized("memory/a.md" => lines)
    diverge("memory/a.md")
    File.chmod(0o600, File.join(@main, "memory/a.md"))
    File.chmod(0o640, File.join(@tree, "memory/a.md"))

    code, out, err = sync

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_conflict(out, "memory/a.md", "properties changed on both sides")
    assert_merged("memory/a.md")
    assert_equal [0o600, 0o640], [@main, @tree].map { File.stat(File.join(it, "memory/a.md")).mode & 0o777 }
    assert_no_leftovers
  end

  # Decision of the user of 2026-12-15: the simulation runs without the helper, and a regular file
  # changed on both sides is a merge that wt sync will try. The directory of the pair is read-only:
  # a run of the helper could not be created there, and the command would fail.
  def test_dry_run_and_status_show_a_pending_merge_and_run_no_helper
    synchronized("memory/a.md" => lines, "memory/b.md" => lines)
    diverge("memory/a.md")
    write_file(@main, "memory/b.md", lines(4 => "hub\n"))
    write_file(@tree, "memory/b.md", lines(4 => "worktree\n"))
    diverge("memory/new.md")
    replicas = -> { [@main, @tree].map { |dir| snapshot(dir).reject { it.start_with?(".git") } } }
    before = replicas.call
    pending = %w[memory/a.md memory/b.md memory/new.md].map { "[PENDING] #{@tree}: merge #{it}" }
    File.chmod(0o555, pair_dir)

    code, out, err = sync("--dry-run")

    assert_equal [0, ""], [code, err], out
    assert_equal pending, out.lines(chomp: true).sort
    code, out, err = sync("--dry-run", "--json")

    assert_equal [0, ""], [code, err]
    assert_equal %w[memory/a.md memory/b.md memory/new.md].map { {"path" => it, "change" => "merge"} },
      JSON.parse(out)["pairs"].first["pending"].sort_by { it["path"] }
    code, out, err = wt("status", dir: @tree)

    assert_equal [0, ""], [code, err], out
    pending.each { assert_includes out, "#{it}\n" }
    assert_equal before, replicas.call
    assert_empty conflict_entries

    # The read-only directory stops a run that wants the helper.
    code, out, = sync

    assert_equal 20, code
    assert_includes out, "cannot prepare the merge of the pair in #{pair_dir}: "
    assert_equal before, replicas.call
  end

  def test_dry_run_without_auto_merge_text_shows_the_conflict
    configure("auto_merge_text: false\n")
    synchronized("memory/a.md" => lines)
    diverge("memory/a.md")

    code, out, err = sync("--dry-run")

    assert_equal [10, CONFLICT_MESSAGE], [code, err]
    assert_equal ["[CONFLICT] #{@tree}: memory/a.md (contents changed on both sides)"], out.lines(chomp: true)
    assert_empty merge_runs
  end

  # A link on one side and a file on the other is no merge in the simulation either.
  def test_dry_run_shows_a_link_against_a_file_as_a_conflict
    synchronized("memory/a.md" => lines, "memory/target.md" => "target\n")
    File.delete(File.join(@tree, "memory/a.md"))
    File.symlink("target.md", File.join(@tree, "memory/a.md"))
    write_file(@main, "memory/a.md", lines(0 => "hub\n"))

    code, out, = sync("--dry-run")

    assert_equal 10, code, out
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (conflicting updates)\n"
    refute_includes out, "merge memory/a.md"
  end

  # Unison runs the helper with a path alone: started by hand, the helper finds no run of wt.
  def test_the_helper_outside_wt_sync_refuses_and_writes_nothing
    synchronized("memory/a.md" => lines)
    write_file(@main, "memory/.unison.merge1-a.md", lines(0 => "hub\n"))
    write_file(@main, "memory/.unison.merge2-a.md", lines(8 => "worktree\n"))
    write_file(@main, "memory/.unison.mergearch-a.md", lines)
    fake_run = File.join(pair_dir, "merge-0123456789abcdef")
    Dir.mkdir(fake_run)
    locked_run = File.join(pair_dir, "merge-fedcba9876543210")
    Dir.mkdir(locked_run)
    File.write(File.join(locked_run, "lock"), "")
    before = snapshot

    [[{}, @tree], [{}, @main], [{"WT_MERGE_DIR" => fake_run, "WT_HUB" => @main}, @main]].each do |env, dir|
      assert_equal [20, "", OUTSIDE], wt("merge-helper", "memory/a.md", dir:, env:), env.inspect
    end
    # wt holds the exclusive flock while it removes a run.
    File.open(File.join(locked_run, "lock")) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      assert_equal [20, "", OUTSIDE], wt("merge-helper", "memory/a.md", dir: @main, env: {"WT_MERGE_DIR" => locked_run, "WT_HUB" => @main})
    end

    assert_equal before, snapshot
  end

  def test_the_helper_is_internal
    status, stdout, stderr = wt("merge-helper", dir: @tree)

    assert_equal [64, ""], [status, stdout]
    assert_equal "wt: usage: wt merge-helper <path>\n", stderr
    assert_equal [64, ""], wt("merge-helper", "a", "b", dir: @tree).first(2)
    code, out, = wt("help", dir: @tree)

    assert_equal 0, code
    refute_includes out, "merge-helper"
  end

  # A helper that outlived a killed wt may still write NEW in the hub: every command waits for it up
  # to lock_timeout_seconds, and only then removes its run (decision of the user of 2026-12-15).
  def test_a_run_whose_helper_still_runs_stops_wt_until_the_helper_ends
    synchronized("memory/a.md" => lines)
    configure("lock_timeout_seconds: 0.2\n")
    orphan = File.join(pair_dir, "merge-0123456789abcdef")
    Dir.mkdir(orphan, 0o700)
    File.write(File.join(orphan, "lock"), "")
    write_file(@main, "memory/a.md", lines(0 => "hub\n"))
    before = [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]

    reader, writer = IO.pipe
    helper = spawn(RbConfig.ruby, "-e", <<~RUBY, File.join(orphan, "lock"), out: writer)
      File.open(ARGV[0]) do |lock|
        lock.flock(File::LOCK_SH)
        puts "held"
        $stdout.flush
        sleep 30
      end
    RUBY
    writer.close
    assert_equal "held\n", reader.gets

    begin
      code, out, err = sync

      assert_equal 20, code, [out, err].inspect
      assert_includes out + err, "a merge helper of an interrupted run is still running in #{orphan} (waited 0.2 seconds); " \
                                 "nothing was synchronized"
      assert_path_exists orphan
      assert_equal before, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
    ensure
      Process.kill("KILL", helper)
      Process.wait(helper)
      reader.close
    end

    code, out, err = sync

    assert_equal [0, "[OK] #{@tree}: synchronization complete\n", ""], [code, out, err]
    refute_path_exists orphan
    assert_equal [lines(0 => "hub\n")] * 2, [read(@main, "memory/a.md"), read(@tree, "memory/a.md")]
  end
end
