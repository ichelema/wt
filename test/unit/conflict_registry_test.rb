# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The registry of the conflicts without Unison: the errors of a write keep their text whatever bytes
# the paths hold (finding #3 of PR #9).
class ConflictRegistryTest < Minitest::Test
  Repository = Data.define(:state_dir, :main_worktree)

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-registry"))
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  # A replica file that wt cannot read while it copies it: the error names a path of bytes that are
  # not ASCII, and the message of the registry is UTF-8 text. One error of the pair, never an
  # Encoding::CompatibilityError.
  [["non_ascii", "café ñ"], ["not_utf8", "caf\xE9".b]].each do |name, folder|
    define_method(:"test_an_unreadable_replica_in_a_#{name}_repository_is_an_error_of_the_pair") do
      root = File.join(@dir.b, folder.b).force_encoding(Encoding::UTF_8)
      hub = File.join(root, "hub")
      tree = File.join(root, "tree")
      [File.join(root, "state", "conflicts"), File.join(hub, "memory"), File.join(tree, "memory")].each { FileUtils.mkdir_p(it) }
      File.write(File.join(hub, "memory", "a.md"), "hub\n")
      File.write(File.join(tree, "memory", "a.md"), "tree\n")
      File.chmod(0o000, File.join(tree, "memory", "a.md"))
      registry = Wt::ConflictRegistry.new(Repository.new(state_dir: File.join(root, "state"), main_worktree: hub))
      pair = Wt::Pairs::Pair.new(id: "0123456789abcdef", worktree: tree, dir: File.join(root, "pair"))

      ids, failures = registry.update(pair, conflicts: [["memory/a.md", "contents changed on both sides"]], errors: [],
        paths: ["memory"])

      assert_equal [nil], ids
      assert_equal 1, failures.size
      path, message = failures.first
      assert_equal "memory/a.md", path
      # Text keeps the bytes of the paths, as every message of wt: the JSON output scrubs them.
      assert_equal Encoding::UTF_8, message.encoding
      assert_match(/\Acannot record the conflict in .*: Permission denied/n, message.b)
      assert_empty Dir.children(File.join(root, "state", "conflicts"))
    end
  end
end
