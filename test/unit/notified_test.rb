# frozen_string_literal: true

require "test_helper"
require "json"
require "tmpdir"

# The registry of the Stop hook in state/notified.json, without Git and Unison (ICH-779): what is
# not valid counts as no mark (reading approved with the plan, R15), and a write is whole or fails.
class NotifiedTest < Minitest::Test
  Repository = Data.define(:state_dir)

  ID = "c-0123abcd"
  TIME = "2026-12-19T10:00:00Z"

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-notified"))
    @notified = Wt::Notified.new(Repository.new(state_dir: @dir))
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  def test_the_path_is_in_the_state_directory
    assert_equal File.join(@dir, "state", "notified.json"), @notified.path
  end

  def test_a_missing_file_has_no_marks
    assert_empty @notified.read
    refute_predicate @notified, :discarded?
  end

  # What read leaves out makes the file need a write, even when no valid mark changes.
  def test_discarded_says_whether_read_left_something_out
    valid = {"session" => "s", "key" => ID, "time" => TIME}
    {JSON.generate({"version" => 1, "notified" => [valid]}) => false, JSON.generate({"version" => 1, "notified" => []}) => false,
     JSON.generate({"version" => 1, "notified" => [valid, "x"]}) => true, JSON.generate({"version" => 2}) => true,
     "not json" => true}.each do |content, discarded|
      write(content)
      @notified.read

      assert_equal discarded, @notified.discarded?, content
    end
  end

  # Text that is not JSON, bytes that are not UTF-8, another version, another shape, a directory.
  def test_a_file_that_is_not_valid_has_no_marks
    valid = {"session" => "s", "key" => ID, "time" => TIME}
    ["not json", "", "\xFF\xFE", "null", "[]", JSON.generate([valid]), JSON.generate({"notified" => [valid]}),
      JSON.generate({"version" => 2, "notified" => [valid]}), JSON.generate({"version" => "1", "notified" => [valid]}),
      JSON.generate({"version" => 1, "notified" => {"s" => valid}}), JSON.generate({"version" => 1})].each do |content|
      write(content)

      assert_empty @notified.read, content.inspect
    end
    FileUtils.rm_f(@notified.path)
    FileUtils.mkdir_p(@notified.path)

    assert_empty @notified.read
  end

  # A mark that is not valid is dropped; the valid ones stay, in their order.
  def test_the_marks_that_are_not_valid_are_dropped
    attach = Wt::Notified.attach_key("/tmp/w")
    kept = [{"session" => "s", "key" => ID, "time" => TIME}, {"session" => "t", "key" => attach, "time" => TIME}]
    dropped = [nil, "s", [], {"session" => "", "key" => ID, "time" => TIME}, {"session" => 1, "key" => ID, "time" => TIME},
      {"key" => ID, "time" => TIME}, {"session" => "s", "key" => "c-0123", "time" => TIME},
      {"session" => "s", "key" => "C-0123ABCD", "time" => TIME}, {"session" => "s", "key" => "attach:", "time" => TIME},
      {"session" => "s", "key" => "attach:!!", "time" => TIME}, {"session" => "s", "key" => 7, "time" => TIME},
      {"session" => "s", "key" => ID, "time" => 5}, {"session" => "s", "key" => ID}]
    write(JSON.generate({"version" => 1, "notified" => [dropped.first(7), kept.first, dropped.drop(7), kept.last].flatten(1)}))

    assert_equal [Wt::Notified::Mark.new(session: "s", key: ID, time: TIME), Wt::Notified::Mark.new(session: "t", key: attach, time: TIME)],
      @notified.read
  end

  # The write creates the state directory, leaves no temporary file and is private.
  def test_a_write_is_read_back
    marks = [Wt::Notified::Mark.new(session: "s", key: ID, time: TIME),
      Wt::Notified::Mark.new(session: "t", key: Wt::Notified.attach_key("/tmp/w\xE9rk".b), time: TIME)]

    @notified.write(marks)

    assert_equal marks, @notified.read
    assert_equal ["notified.json"], Dir.children(File.dirname(@notified.path))
    assert_equal 0o600, File.stat(@notified.path).mode & 0o777
    assert_equal({"version" => 1, "notified" => marks.map { {"session" => it.session, "key" => it.key, "time" => it.time} }},
      JSON.parse(File.read(@notified.path)))
    assert File.read(@notified.path).end_with?("}\n")
    @notified.write([])

    assert_empty @notified.read
  end

  # A registry that cannot be written raises the Error of wt, with the path.
  def test_a_write_that_fails_names_the_file
    FileUtils.mkdir_p(@notified.path)

    error = assert_raises(Wt::Error) { @notified.write([Wt::Notified::Mark.new(session: "s", key: ID, time: TIME)]) }

    assert error.message.start_with?("cannot write #{@notified.path}: "), error.message
    FileUtils.rm_rf(File.dirname(@notified.path))
    File.write(File.dirname(@notified.path), "")

    assert_raises(Wt::Error) { @notified.write([]) }
  end

  # The key of a worktree keeps its bytes, also when they are not UTF-8; a conflict has no worktree.
  def test_the_key_of_a_worktree
    worktree = "/tmp/w\xE9rk".b
    key = Wt::Notified.attach_key(worktree)

    assert key.start_with?("attach:"), key
    assert_equal worktree, Wt::Notified.worktree(key).b
    assert_nil Wt::Notified.worktree(ID)
  end

  private

  def write(content)
    FileUtils.mkdir_p(File.dirname(@notified.path))
    File.binwrite(@notified.path, content)
  end
end
