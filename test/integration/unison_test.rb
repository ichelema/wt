# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"

# The Unison adapter with the real Unison, on two plain directories.
class UnisonTest < Minitest::Test
  include GitSandbox

  # A file name with a space, a non-ASCII letter, a byte that is not UTF-8 and a line break.
  HOSTILE_NAMES = ["with space.md", "caffè ñ.md", "caf\xE9.md", "line\nbreak.md"].freeze

  def setup
    @hub = File.join(sandbox, "hub")
    @tree = File.join(sandbox, "tree")
    @pair = File.join(sandbox, "pair")
    [@hub, @tree, @pair].each { FileUtils.mkdir_p(it) }
    @unison = Wt::Unison.new
  end

  def teardown
    assert_empty Dir.children(home), "Unison wrote in HOME"
  ensure
    super
  end

  def sync(paths = ["memory"], hub: @hub, tree: @tree, simulate: false)
    @unison.sync(pair_dir: @pair, roots: [hub, tree], paths:, simulate:)
  end

  def test_first_synchronization_copies_the_files_and_keeps_the_state_in_the_pair_directory
    write_file(@hub, "memory/sub/notes.md", "notes\n")
    write_file(@hub, "CLAUDE.md", "rules\n")

    result = sync(%w[memory CLAUDE.md])

    assert result.success?
    assert_equal [0, true, false], [result.status, result.complete, result.indeterminate]
    assert_equal "notes\n", File.read(File.join(@tree, "memory/sub/notes.md"))
    assert_equal "rules\n", File.read(File.join(@tree, "CLAUDE.md"))
    assert_equal 2, Dir.children(@pair).grep(/\Aar\h{32}\z/).size
    assert_path_exists File.join(@pair, "unison.log")
  end

  def test_a_path_outside_the_list_is_not_synchronized
    write_file(@hub, "memory/a.md", "a\n")
    write_file(@hub, "src/code.rb", "code\n")

    assert sync.success?
    refute_path_exists File.join(@tree, "src")
  end

  def test_nothing_to_do_is_a_success
    write_file(@hub, "memory/a.md", "a\n")
    sync

    result = sync

    assert result.success?
    assert_equal [[], []], [result.skipped, result.failed]
  end

  # A runner whose Unison finds no program for the merge helper, as when wt was killed and its process is gone:
  # a binary is its own helper, through /proc/<pid>/exe.
  class NoHelper < Wt::Runner
    def run(*command, env: {}, **) = super(*command, env: env.merge("WT_RUBY" => "/proc/0/exe"), **)
  end

  def test_a_merge_helper_that_does_not_start_leaves_both_replicas
    write_file(@hub, "memory/a.md", "1\n2\n3\n4\n5\n")
    sync
    write_file(@hub, "memory/a.md", "hub\n2\n3\n4\n5\n")
    write_file(@tree, "memory/a.md", "1\n2\n3\n4\ntree\n")

    result = Wt::Unison.new(runner: NoHelper.new).sync(pair_dir: @pair, roots: [@hub, @tree], paths: ["memory"], merge: @pair)

    refute_predicate result, :success?
    assert_equal ["memory/a.md"], result.failed.map(&:first)
    assert_equal ["hub\n2\n3\n4\n5\n", "1\n2\n3\n4\ntree\n"], [@hub, @tree].map { File.read(File.join(it, "memory/a.md")) }
    assert_equal ["a.md"], Dir.children(File.join(@hub, "memory"))
  end

  # E24: the same change on both sides is "Nothing to do" with another sentence.
  def test_identical_changes_on_both_sides_are_a_success
    write_file(@hub, "memory/a.md", "a\n")
    sync
    write_file(@hub, "memory/a.md", "same\n")
    write_file(@tree, "memory/a.md", "same\n")

    result = sync

    assert result.success?
    assert_equal [0, true, false], [result.status, result.complete, result.indeterminate]
  end

  # T29: a rewrite in place with the same size and the old modification time is still a change.
  def test_t29_a_rewrite_with_the_same_size_and_time_is_propagated
    path = write_file(@hub, "memory/a.md", "aaaa\n")
    sync
    time = File.mtime(path)
    File.write(path, "bbbb\n")
    File.utime(time, time, path)

    assert sync.success?
    assert_equal "bbbb\n", File.read(File.join(@tree, "memory/a.md"))
  end

  def test_additions_changes_and_deletions_go_both_ways
    write_file(@hub, "memory/keep.md", "1\n")
    write_file(@hub, "memory/gone.md", "1\n")
    sync
    write_file(@tree, "memory/sub/new.md", "new\n")
    write_file(@hub, "memory/keep.md", "2\n")
    File.delete(File.join(@tree, "memory/gone.md"))

    assert sync.success?
    assert_equal "new\n", File.read(File.join(@hub, "memory/sub/new.md"))
    assert_equal "2\n", File.read(File.join(@tree, "memory/keep.md"))
    refute_path_exists File.join(@hub, "memory/gone.md")
  end

  # Status 1: the paths changed on both sides are skipped and keep their content.
  def test_conflicts_are_skipped_with_their_names_also_when_the_names_are_hostile
    HOSTILE_NAMES.each { write_file(@hub, "memory/#{it}", "base\n") }
    sync
    HOSTILE_NAMES.each do
      write_file(@hub, "memory/#{it}", "hub\n")
      write_file(@tree, "memory/#{it}", "tree\n")
    end

    result = sync

    assert_equal [1, true, false], [result.status, result.complete, result.indeterminate]
    refute result.success?
    assert_equal HOSTILE_NAMES.map { ["memory/#{it}".b, "contents changed on both sides"] }.sort,
      result.skipped.map { |path, reason| [path.b, reason] }.sort
    HOSTILE_NAMES.each do
      assert_equal "hub\n", File.read(File.join(@hub, "memory/#{it}"))
      assert_equal "tree\n", File.read(File.join(@tree, "memory/#{it}"))
    end
  end

  # The reason of a skipped path can hold parentheses and a line break: "Error in scanning
  # directory:\nPermission denied [opendir(...)]".
  def test_an_unreadable_directory_is_a_skipped_path_with_its_reason
    write_file(@hub, "memory/d/sub/a.md", "a\n")
    sync
    write_file(@hub, "memory/b.md", "b\n")
    File.chmod(0o000, File.join(@hub, "memory/d/sub"))

    result = sync

    assert_equal [1, false], [result.status, result.indeterminate]
    assert_equal ["memory/d/sub"], result.skipped.map(&:first)
    assert_match(/\AError in scanning directory: Permission denied \[opendir\(.*\)\]\z/, result.skipped.first.last)
    assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
  ensure
    File.chmod(0o700, File.join(@hub, "memory/d/sub"))
  end

  # Status 2: a transfer error names the path and the reason.
  def test_a_transfer_error_is_a_failed_path_with_its_reason
    write_file(@hub, "memory/ro/old.md", "old\n")
    sync
    write_file(@hub, "memory/ro/new.md", "new\n")
    File.chmod(0o500, File.join(@tree, "memory/ro"))

    result = sync

    assert_equal [2, false, false], [result.status, result.complete, result.indeterminate]
    assert_equal ["memory/ro/new.md"], result.failed.map(&:first)
    assert_match(/Permission denied/, result.failed.first.last)
  ensure
    File.chmod(0o700, File.join(@tree, "memory/ro"))
  end

  # Status 3: confirmbigdel stops a run that would empty a whole shared path.
  def test_emptying_a_whole_path_is_aborted
    write_file(@hub, "memory/a.md", "a\n")
    sync
    File.delete(File.join(@tree, "memory/a.md"))

    result = sync

    assert_equal [3, true], [result.status, result.aborted]
    assert_includes result.diagnostic, "Aborting"
    assert_path_exists File.join(@hub, "memory/a.md")
  end

  # Section 14, E11: nothing changes on either side, and the pending changes are listed.
  def test_simulation_lists_the_pending_changes_and_changes_no_replica
    write_file(@hub, "memory/a.md", "a\n")
    sync
    write_file(@hub, "memory/a.md", "changed\n")
    write_file(@tree, "memory/new.md", "new\n")
    before = [snapshot(@hub), snapshot(@tree)]

    result = sync(simulate: true)

    assert_equal [1, false], [result.status, result.indeterminate]
    assert_equal before, [snapshot(@hub), snapshot(@tree)]
    assert_equal [["memory/a.md", "would update a file with noupdate or noupdatepartial set"],
      ["memory/new.md", "would create a file with nocreation or nocreationpartial set"]],
      result.skipped.sort
    assert sync.success?
    assert_equal "changed\n", File.read(File.join(@tree, "memory/a.md"))
    assert_equal "new\n", File.read(File.join(@hub, "memory/new.md"))
  end

  # E23: Unison drops the white space at the end of a root and would synchronize another directory.
  def test_roots_with_hostile_names_work
    ["root with space", "root è", "root\xE9", "space at the end ", "tab at the end\t", "root\rreturn"].each_with_index do |name, index|
      base = File.join(sandbox, "case#{index}")
      hub = File.join(base, "hub")
      tree = File.join(base, name)
      FileUtils.mkdir_p(tree)
      write_file(hub, "memory/a.md", "a\n")
      @pair = File.join(base, "pair")
      FileUtils.mkdir_p(@pair)

      assert sync(hub:, tree:).success?, name.inspect
      assert_equal "a\n", File.read(File.join(tree, "memory/a.md")), name.inspect
      assert_equal ["hub", "pair", name].sort, Dir.children(base).sort, name.inspect
      write_file(tree, "memory/b.md", "b\n")

      assert_equal [["memory/b.md", "would create a file with nocreation or nocreationpartial set"]],
        sync(hub:, tree:, simulate: true).skipped, name.inspect
    end
  end

  # E35: Unison keeps the name of a root only up to its line break in its archive, and starts from
  # scratch at the next run. A root with a line break, anywhere in its path, never reaches Unison.
  def test_roots_with_a_line_break_stop_before_unison
    ["root\nbreak", "break at the end\n"].each_with_index do |name, index|
      base = File.join(sandbox, "case#{index}")
      write_file(File.join(base, "hub"), "memory/a.md", "a\n")
      @pair = File.join(base, "pair")
      FileUtils.mkdir_p(@pair)
      [[File.join(base, "hub"), File.join(base, name)], [File.join(base, name), File.join(base, "hub")]].each do |hub, tree|
        FileUtils.mkdir_p(tree)
        error = assert_raises(Wt::Error, name.inspect) { sync(hub:, tree:) }

        assert_equal 20, error.exit_code
        assert_includes error.message, "#{File.join(base, name).gsub("\n", "\\n")}: wt does not synchronize a directory whose path contains a line break"
        assert_empty Dir.children(@pair), "Unison ran"
      end
      refute_path_exists File.join(base, name, "memory")
    end
  end

  def test_a_missing_pair_directory_stops_before_unison
    error = assert_raises(Wt::Error) do
      @unison.sync(pair_dir: File.join(sandbox, "none"), roots: [@hub, @tree], paths: ["memory"])
    end

    assert_equal 20, error.exit_code
    assert_includes error.message, "the state directory of the pair is missing"
  end
end
