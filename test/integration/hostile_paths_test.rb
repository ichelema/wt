# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# Every command that reads paths runs in each hostile case, in the clean environment of WtCommand:
# it either works or refuses with one line and 20, never with a Ruby backtrace.
class HostilePathsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /

  HostilePaths::NAMES.each do |name|
    define_method(:"test_init_and_doctor_in_the_#{name}_case") do
      hostile = hostile_case(name)
      state = File.join(hostile.main, ".git", "unison")

      code, out, err = wt_in(hostile, "init")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
      else
        assert_equal [0, ""], [code, err]
        assert_includes out.b, "Initialized wt in #{state}\n".b
      end

      code, out, err = wt_in(hostile, "doctor")

      refute_match BACKTRACE, err
      assert_equal [hostile.refusal ? 20 : 0, ""], [code, err]
      if hostile.refusal
        assert_includes out.b, "failed   repository: ".b
        assert_includes out.b, hostile.refusal.b
      else
        assert_includes out.b, "ok       state: #{state}\n".b
      end

      code, out, err = wt_in(hostile, "doctor", "--json")
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      refute_match BACKTRACE, err
      assert_equal [hostile.refusal ? 20 : 0, ""], [code, err]
      assert_equal !hostile.refusal, report["ok"]
      assert_equal(hostile.refusal ? "failed" : "ok", report["checks"].find { it["name"] == "repository" }["status"])
    end

    # The rows of Git, as Git prints the paths: byte for byte, also with a line break (ICH-731).
    define_method(:"test_list_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first

      code, out, err = wt_in(hostile, "list")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        next
      end

      assert_equal [0, ""], [code, err]
      assert out.b.start_with?("[HUB] #{hostile.main}: main\n".b), out
      listed = git(hostile.main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /)
      listed.drop(1).each { assert_includes out.b, "[NOT REGISTERED] #{it.delete_prefix("worktree ")}: detached ".b }
    end

    # A linked worktree where Unison runs gets a conflict first: its entry comes back with the path
    # as Git prints it, byte for byte in the text and with U+FFFD in the JSON.
    define_method(:"test_conflicts_in_the_#{name}_case") do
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

      code, out, err = wt_in(hostile, "conflicts")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        next
      end

      assert_equal [0, ""], [code, err]
      expected = linked ? "[CONFLICT] #{hostile.dir}: memory/a.md (merge conflict)\n" : "No open conflicts\n"

      assert out.b.start_with?(expected.b), out
      code, out, err = wt_in(hostile, "conflicts", "--json")
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      assert_equal [0, ""], [code, err]
      assert_equal(linked ? [hostile.dir.scrub] : [], report["conflicts"].map { it["worktree"] })
    end

    define_method(:"test_sync_in_the_#{name}_case") do
      hostile = hostile_case(name)

      code, out, err = wt_in(hostile, "init")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_equal 0, wt("init", dir: hostile.main).first
      else
        assert_equal [0, ""], [code, err]
      end
      write_file(hostile.main, "memory/a.md", "a\n")

      code, out, err = wt_in(hostile, "sync")

      refute_match BACKTRACE, err
      refusal = hostile.refusal || hostile.unison_refusal
      if refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(refusal)}.*\n\z/, err)
      else
        assert_equal [0, ""], [code, err]
        assert_equal "a\n", File.read(File.join(hostile.dir, "memory/a.md"))
      end

      code, out, err = wt("sync", "--all", "--json", dir: hostile.main)
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      refute_match BACKTRACE, err
      if hostile.unison_refusal
        # The hub itself has a line break: no pair runs, and no worktree receives the file.
        assert_equal [20, ""], [code, err]
        assert_equal [false, 20], report.values_at("ok", "code")
        assert_includes report["message"], hostile.unison_refusal
        refute_path_exists File.join(hostile.dir, "memory")
        return
      end

      assert_equal [0, ""], [code, err]
      assert_equal [true, true, true], report.values_at("ok", "all", "converged")
      listed = git(hostile.main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /)
      listed.drop(1).each { assert_equal "a\n", File.read(File.join(it.delete_prefix("worktree "), "memory/a.md")), it }
    end
  end

  # Nine numbered lines, with the line at every index of +changes+ replaced.
  def numbered(changes = {})
    content = (1..9).map { "line #{it}\n" }
    changes.each { |index, text| content[index] = text }
    content.join
  end

  # ICH-740: the merge helper finds the files of Unison in a hub whose path holds these bytes, and
  # wt reads its records back: a clean merge and a conflict with its candidate. Where wt refuses to
  # run Unison, no helper runs. The superproject case runs in the hub: it gets a linked worktree.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_merge_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      state = File.join(hostile.main, ".git", "unison")
      write_file(hostile.main, "memory/a.md", numbered)
      write_file(hostile.main, "memory/b.md", numbered)
      refusal = hostile.refusal || hostile.unison_refusal
      if refusal
        code, out, err = wt_in(hostile, "sync")

        refute_match BACKTRACE, err
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(refusal)}.*\n\z/, err)
        assert_empty Dir.glob(File.join(state, "pairs", "*", "merge-*"))
        next
      end

      tree = (hostile.dir == hostile.main) ? add_worktree(hostile.main, File.join(sandbox, "linked"), "--detach") : hostile.dir
      assert_equal 0, wt("sync", dir: tree).first
      write_file(hostile.main, "memory/a.md", numbered(0 => "hub\n"))
      write_file(tree, "memory/a.md", numbered(8 => "worktree\n"))
      write_file(hostile.main, "memory/b.md", numbered(4 => "hub\n"))
      write_file(tree, "memory/b.md", numbered(4 => "worktree\n"))

      code, out, err = wt("sync", dir: tree)

      refute_match BACKTRACE, err
      assert_equal [10, "wt: unresolved conflict: the conflicting paths were left as they are\n"], [code, err], out
      assert_includes out.b, "[CONFLICT] #{tree}: memory/b.md (merge conflict)\n".b
      merged = numbered(0 => "hub\n", 8 => "worktree\n")

      assert_equal [merged, merged], [hostile.main, tree].map { File.read(File.join(it, "memory/a.md")) }
      assert_equal [numbered(4 => "hub\n"), numbered(4 => "worktree\n")], [hostile.main, tree].map { File.read(File.join(it, "memory/b.md")) }
      entries = Dir.glob(File.join(state, "conflicts", "c-*", "metadata.json")).map { JSON.parse(File.read(it)) }

      assert_equal [["merge conflict", {"available" => true}]], entries.map { it.values_at("kind", "base") }
      assert entries.first["snapshots"].last.key?("candidate"), entries.inspect
      assert_empty Dir.glob(File.join(state, "pairs", "*", "merge-*"))
      [hostile.main, tree].each { assert_empty Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: it), it }
    end
  end

  # The leftovers of an interrupted merge that a test plants in the hub: one whose name is not
  # UTF-8, inside a shared directory, and one next to a shared file, which wt checks with Git.
  LEFTOVERS = {"memory/.unison.merge1-caf\xE9.md".b => "hub\n", ".unison.merge1-CLAUDE.md".b => "rules\n"}.freeze

  # The folders in .git/unison/state/merge-leftovers/ of +main+, with the root and the path of their
  # metadata as bytes and the content of the leftover.
  def moved_leftovers(main)
    Dir.glob(File.join(main, ".git", "unison", "state", "merge-leftovers", "*")).map do |folder|
      data = JSON.parse(File.read(File.join(folder, "metadata.json")))
      [data["root"].unpack1("m0"), data["path"].unpack1("m0"), File.binread(File.join(folder, "file"))]
    end
  end

  # ICH-741: the leftovers of the hub leave it before Unison runs, whatever bytes the paths hold, and
  # reach no worktree. Where wt refuses to run Unison they stay where they are.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_leftovers_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      write_file(hostile.main, "memory/a.md", "a\n")
      LEFTOVERS.each { |path, content| write_file(hostile.main.b, path, content) }
      refusal = hostile.refusal || hostile.unison_refusal
      if refusal
        code, out, err = wt_in(hostile, "sync")

        refute_match BACKTRACE, err
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(refusal)}.*\n\z/, err)
        LEFTOVERS.each { |path, content| assert_equal content, File.binread(File.join(hostile.main.b, path)) }
        assert_empty moved_leftovers(hostile.main)
        next
      end

      tree = (hostile.dir == hostile.main) ? add_worktree(hostile.main, File.join(sandbox, "linked"), "--detach") : hostile.dir

      code, out, err = wt_in(hostile, "sync")

      refute_match BACKTRACE, err
      assert_equal [0, ""], [code, err], out
      LEFTOVERS.each_key do |path|
        assert_match(/^\[LEFTOVER\] #{Regexp.escape(hostile.main.b)}: #{Regexp.escape(path)} moved to /n, out.b)
        refute_path_exists File.join(hostile.main.b, path)
      end
      assert_equal LEFTOVERS.map { |path, content| [hostile.main.b, path, content.b] }.sort, moved_leftovers(hostile.main).sort
      assert_equal "a\n", File.read(File.join(tree, "memory/a.md"))
      [hostile.main, tree].each { assert_empty Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: it), it }

      # The JSON text is UTF-8: a byte that is not becomes U+FFFD, as for every path of wt.
      write_file(hostile.main, "memory/.unison.merge2-a.md", "tree\n")
      code, out, err = wt("sync", "--json", dir: tree)
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      assert_equal [0, ""], [code, err]
      assert_equal [[hostile.main.scrub, "memory/.unison.merge2-a.md"]], report["leftovers"].map { it.values_at("root", "path") }
    end
  end

  LOCALES = %w[C en_US.UTF-8].freeze
  HOSTILE_FILES = ["città/file.md".b, "caf\xE9/file.md".b].freeze

  # The temporary copy of a directory that Unison did not finish (section 14, E67), with names that are not
  # ASCII inside, in a repository whose path is not ASCII either: it moves out of the replica in every
  # locale, also with a directory that is read-only.
  %i[non_ascii not_utf8].each do |name|
    define_method(:"test_the_temporary_copy_of_a_directory_moves_in_the_#{name}_case") do
      hostile = hostile_case(name)
      main = hostile.main
      assert_equal 0, wt("init", dir: main).first
      write_file(main, "memory/a.md", "a\n")
      assert_equal 0, wt("sync", "--all", dir: main).first
      archive = Dir.glob("*/ar*", base: File.join(main, ".git", "unison", "pairs")).first
      leftover = "memory/.unison.new.#{File.basename(archive).delete_prefix("ar")}.unison.tmp"

      LOCALES.each do |locale|
        HOSTILE_FILES.each { write_file(File.join(main.b, leftover), it, "half\n") }
        File.chmod(0o500, File.join(main.b, leftover, "città".b))

        code, out, err = wt("sync", "--all", dir: main, env: {"LC_ALL" => locale})

        assert_equal [0, ""], [code, err], locale
        assert_includes out.b, "[LEFTOVER] #{main}: #{leftover} moved to ".b
        refute_path_exists File.join(main, leftover)
      end
    end
  end

  PRUNED = %w[conflicts state/kept state/merge-leftovers].freeze

  # What `wt prune` deletes in .git/unison of +main+, written by hand: also where Unison does not run, and
  # with names that are not ASCII inside every directory. Returns the lines of its report, as bytes.
  def prunable(main, worktree)
    state = File.join(main.b, ".git", "unison")
    closed = "2026-12-30T10:11:12Z"
    side = {"type" => "missing"}
    entry = {"version" => 1, "id" => "c-0123abcd", "pair" => "0123456789abcdef", "worktree" => [worktree.b].pack("m0"),
             "path" => ["memory/caf\xE9.md".b].pack("m0"), "kind" => "merge conflict", "opened" => closed, "status" => "resolved",
             "resolved" => closed, "base" => {"available" => false},
             "snapshots" => [{"time" => closed, "reason" => "merge conflict", "hub" => side, "worktree" => side}]}
    leftover = {"version" => 1, "root" => [main.b].pack("m0"), "path" => ["memory/città".b].pack("m0"), "time" => closed}
    folders = ["conflicts/c-0123abcd/manual", "conflicts/.new-0123456789abcdef", "state/kept/fedcba9876543210/memory",
      "state/merge-leftovers/20261230T101112Z-0123abcd/file"]
    folders.product(HOSTILE_FILES) { |folder, file| write_file(File.join(state, folder), file, "copy\n") }
    folders.each { File.chmod(0o500, File.join(state, it, "città".b)) }
    File.write(File.join(state, "conflicts/c-0123abcd/metadata.json"), JSON.generate(entry))
    File.write(File.join(state, "state/merge-leftovers/20261230T101112Z-0123abcd/metadata.json"), JSON.generate(leftover))
    # Below the hub, wt shortens the path of a worktree: no case here has it there.
    [".git/unison/conflicts/c-0123abcd: memory/caf\xE9.md of ".b + worktree.b + ", closed #{closed}\n".b,
      ".git/unison/conflicts/.new-0123456789abcdef: what an interrupted command left\n".b,
      ".git/unison/state/kept/fedcba9876543210: kept copies of memory/caf\xE9/file.md, memory/città/file.md\n".b,
      ".git/unison/state/merge-leftovers/20261230T101112Z-0123abcd: leftover memory/città of ".b + main.b + "\n".b]
  end

  # ICH-883: the copies go whatever bytes the paths hold, in every locale, also from read-only directories.
  HostilePaths::NAMES.each do |name|
    define_method(:"test_prune_in_the_#{name}_case") do
      hostile = hostile_case(name)
      main = hostile.main
      state = File.join(main.b, ".git", "unison")
      assert_equal 0, wt("init", dir: main).first
      if hostile.refusal
        prunable(main, main)
        code, out, err = wt_in(hostile, "prune")

        refute_match BACKTRACE, err
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        assert_path_exists File.join(state, "conflicts/c-0123abcd/manual")
        next
      end

      LOCALES.each do |locale|
        lines = prunable(main, hostile.dir)

        code, out, err = wt("prune", "--dry-run", dir: hostile.dir, env: {"LC_ALL" => locale})

        assert_equal [0, ""], [code, err], locale
        assert_equal lines.map { "[PENDING] ".b + it }.join, out.b
        code, out, err = wt("prune", dir: hostile.dir, env: {"LC_ALL" => locale})

        assert_equal [0, ""], [code, err], locale
        assert_equal lines.map { "[DELETED] ".b + it }.join, out.b
        assert_empty PRUNED.flat_map { Dir.children(File.join(state, it)) }
      end
      prunable(main, hostile.dir)
      code, out, err = wt("prune", "--json", dir: hostile.dir)
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      assert_equal [0, ""], [code, err]
      assert_equal %w[conflict hidden kept leftover], report["deleted"].map { it["kind"] }
      assert_equal [hostile.dir.scrub, ["memory/caf\uFFFD.md"]], report["deleted"].first.values_at("worktree", "paths")
    end
  end

  # Git variables that a hook inherits do not reach the check of the siblings: the sibling that the
  # hub tracks stays, the one that the worktree does not track leaves.
  def test_leftovers_with_inherited_git_variables
    main = create_repo
    assert_equal 0, wt("init", dir: main).first
    tree = add_worktree(main, File.join(sandbox, "linked"), "--detach")
    commit_file(main, ".unison.merge1-CLAUDE.md", "tracked\n")
    write_file(main, "memory/a.md", "a\n")
    assert_equal 0, wt("sync", dir: tree).first
    write_file(tree, ".unison.merge1-CLAUDE.md", "tree\n")
    write_file(main, "memory/.unison.merge1-a.md", "hub\n")
    git_dir = File.join(main, ".git")

    code, out, err = wt("sync", dir: tree, env: {"GIT_DIR" => git_dir, "GIT_WORK_TREE" => main, "GIT_INDEX_FILE" => File.join(git_dir, "index")})

    assert_equal [0, ""], [code, err], out
    assert_equal [[main, "memory/.unison.merge1-a.md", "hub\n"], [tree, ".unison.merge1-CLAUDE.md", "tree\n"]].sort,
      moved_leftovers(main).sort
    assert_equal "tracked\n", File.read(File.join(main, ".unison.merge1-CLAUDE.md"))
    refute_path_exists File.join(tree, ".unison.merge1-CLAUDE.md")
    assert_empty git(main, "status", "--porcelain")
  end
end
