# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "json"
require "tmpdir"

# The history of the synchronizations (ICH-801) without Unison: its limit, the lines that are not
# valid, the writes that fail, and the text of `wt log` for an entry.
class HistoryTest < Minitest::Test
  Repository = Data.define(:state_dir)
  LIMIT = Wt::History::LIMIT
  SLACK = Wt::History::SLACK

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-history"))
    FileUtils.mkdir_p(File.join(@dir, "state"))
    @history = Wt::History.new(Repository.new(state_dir: @dir))
    @path = File.join(@dir, "state", "history.jsonl")
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  def entry(number = 1, **values)
    Wt::History::Entry.new(time: "2026-12-22T10:00:00Z", pair: "a" * 16, worktree: "/w/tree", outcome: "ok", code: 0,
      registered: false, changes: number, merged: [], conflicts: [], errors: [], **values)
  end

  def changes = @history.read.first.map(&:changes)

  def lines(count) = (1..count).map { |n| @history.send(:dump, entry(n)).then { "#{JSON.generate(it)}\n" } }

  def test_a_missing_file_is_an_empty_history
    assert_equal [[], []], @history.read
    refute_path_exists @path
  end

  # Paths are bytes: they come back as they were, and a reason becomes valid UTF-8.
  def test_an_entry_is_read_back_as_it_was_written
    paths = ["memory/a b.md", "memory/perché.md", "memory/caf\xE9.md", "memory/two\nlines.md"]
    written = entry(3, worktree: "/w/w\xE9rk", outcome: "error", code: 20, registered: true, merged: paths,
      conflicts: paths.map { [it, "merge conflict", "c-12345678"] } + [["memory/x.md", "merge conflict", nil]],
      errors: [[nil, "bad \xE9".b], [paths.last, "failed"]], files: paths.zip(%w[create update delete create]).to_h, resolved: paths)

    assert_nil @history.add(written)
    assert_equal [[written.with(errors: [[nil, "bad \uFFFD"], [paths.last, "failed"]])], []], @history.read
    assert_equal 0o600, File.stat(@path).mode & 0o7777
  end

  # A run adds one line: the file is written again, and gets a new inode, only at the limit.
  def test_the_history_keeps_the_last_entries
    File.write(@path, lines(LIMIT + SLACK - 1).join, perm: 0o600)
    before = File.stat(@path).ino

    assert_nil @history.add(entry(LIMIT + SLACK))
    assert_equal before, File.stat(@path).ino
    assert_equal ((SLACK + 1)..(LIMIT + SLACK)).to_a, changes
    assert_nil @history.add(entry(9999))
    refute_equal before, File.stat(@path).ino
    assert_equal LIMIT, File.readlines(@path).size
    assert_equal [*((SLACK + 2)..(LIMIT + SLACK)), 9999], changes
    assert_equal 0o600, File.stat(@path).mode & 0o7777
    assert_equal ["history.jsonl"], Dir.children(File.dirname(@path))
  end

  def test_the_lines_that_are_not_valid_are_reported_until_the_next_write
    good = lines(2)
    valid = JSON.parse(good.first)
    broken = ["{not json\n", "[]\n", "\xFF\xFE\n".b, "\n", *[{"version" => 2}, {"time" => "now"}, {"worktree" => "%"}, {"outcome" => "odd"},
      {"code" => "0"}, {"changes" => nil}, {"registered" => nil}, {"merged" => ["%"]}, {"merged" => nil}, {"conflicts" => [{}]},
      {"conflicts" => [{"path" => nil, "reason" => "x", "id" => nil}]}, {"errors" => [{"path" => 1, "reason" => "x"}]},
      {"pair" => nil}, {"files" => ["a"]}, {"files" => [{"path" => "%", "change" => "create"}]}, {"files" => [{"path" => "YQ==", "change" => "odd"}]},
      {"resolved" => ["%"]}, {"resolved" => nil}].map { "#{JSON.generate(valid.merge(it))}\n" }]
    broken.each do |line|
      File.binwrite(@path, [good.first, line, good.last].join.b)

      entries, errors = @history.read

      assert_equal [1, 2], entries.map(&:changes), line.inspect
      assert_equal ["#{@path}:2: not a valid entry; the next entry that wt writes removes it"], errors, line.inspect
      assert_nil @history.add(entry(3))
      assert_equal [[1, 2, 3], []], [changes, @history.read.last], line.inspect
    end
  end

  # An entry written before the names of the files (ICH-801) stays.
  def test_an_entry_without_the_names
    old = JSON.parse(lines(1).first).except("files", "resolved")
    File.write(@path, "#{JSON.generate(old)}\n")

    assert_nil @history.add(entry(2, files: {}))
    assert_equal [[entry(1), entry(2, files: {})], []], @history.read
  end

  # A byte that is not UTF-8 inside a string: JSON.parse takes it, and the check of the time raises
  # (finding #2 of the review of PR #20).
  def test_a_value_that_is_not_utf8_is_not_a_valid_entry
    good, last = lines(2)
    File.binwrite(@path, good.b.sub("2026-", "\xFF026-".b) + last)

    entries, errors = @history.read

    assert_equal [[2], ["#{@path}:1: not a valid entry; the next entry that wt writes removes it"]], [entries.map(&:changes), errors]
    assert_nil @history.add(entry(3))
    assert_equal [[2, 3], []], [changes, @history.read.last]
  end

  # The lines of the file are bytes and the new one is UTF-8 text: when both hold a character that is
  # not ASCII, a rewrite must still join them (ICH-814).
  def test_a_rewrite_with_text_that_is_not_ascii
    accented = ->(number) { entry(number, outcome: "error", code: 20, errors: [[nil, "cannot read /caffè/#{number}"]]) }
    old = "#{JSON.generate(@history.send(:dump, accented.call(1)))}\n"
    # A cut line, then the limit of the entries: the two reasons of a rewrite.
    [[old, old[0, 20]], [old] * (LIMIT + SLACK)].each do |stored|
      File.write(@path, stored.join)

      assert_nil @history.add(accented.call(2))
      entries, errors = @history.read

      assert_equal [accented.call(2), []], [entries.last, errors]
      assert_equal [accented.call(1)], entries[0...-1].uniq
      assert_equal [stored.size, LIMIT].min, entries.size
    end
  end

  # A wt killed while it wrote: also a line whole but for its end would join the next one.
  def test_a_cut_last_line_does_not_spoil_the_next_entry
    good, last = lines(2)
    [last[0, 20], last.chomp].each do |cut|
      File.write(@path, good + cut)

      assert_equal 1, @history.read.last.size
      assert_nil @history.add(entry(3))
      assert_equal [[1, 3], []], [changes, @history.read.last]
    end
  end

  # `wt log` takes no lock: the line that another wt is writing is not a broken one.
  def test_a_reader_waits_for_a_line_that_is_being_written
    first, second = lines(2)
    File.write(@path, first + second[0, 20])
    path = @path
    @history.define_singleton_method(:sleep) { |_| File.write(path, second[20..], mode: "a") }

    entries, errors = @history.read

    assert_equal [[1, 2], []], [entries.map(&:changes), errors]
  end

  def test_a_write_that_fails_is_a_message_and_never_an_error
    Dir.mkdir(@path)
    message = @history.add(entry)

    assert message.start_with?("cannot write the history in #{@path}: Is a directory"), message
    assert_equal "cannot read #{@path}: ", assert_raises(Wt::Error) { @history.read }.message[0, "cannot read #{@path}: ".size]
    Dir.rmdir(@path)
    # Any error: a value that JSON refuses, here.
    assert_includes @history.add(entry(1, time: "\xFF")), "cannot write the history in #{@path}: "
    refute_path_exists @path
  end

  def report(*entries, errors: [])
    Wt::LogReport.lines(Wt::Log::Report.new(main: "/w", entries:, errors:, code: 0, message: nil))
  end

  def test_the_lines_of_an_entry
    head = "2026-12-22T10:00:00Z tree:"

    assert_equal ["[OK] #{head} synchronization complete"], report(entry(0))
    assert_equal ["[OK] #{head} new pair, 1 change"], report(entry(1, registered: true))
    assert_equal ["[OK] #{head} 2 changes", "  merged: memory/a.md"], report(entry(2, merged: ["memory/a.md"]))
    assert_equal ["[CONFLICT] #{head} 1 change, 2 conflicts", "  conflict: a (merge conflict) c-12345678", "  conflict: b (conflicting updates)"],
      report(entry(1, outcome: "conflict", conflicts: [["a", "merge conflict", "c-12345678"], ["b", "conflicting updates", nil]]))
    assert_equal ["No synchronizations recorded"], report
    assert_equal ["[ERROR] x:1: broken"], report(errors: ["x:1: broken"])
  end

  # One line for each file: a merge or a closed conflict says more than the change.
  def test_the_names_of_the_files
    files = {"a" => "create", "b" => "update", "c" => "delete", "m" => "update", "r" => "update"}

    assert_equal ["  merged: m", "  created: a", "  updated: b", "  deleted: c", "  resolved: r", "  conflict: x (merge conflict)"],
      report(entry(5, files:, merged: ["m"], resolved: ["r"], conflicts: [["x", "merge conflict", nil]])).drop(1)
  end

  # ICH-808: after an error of the pair, or of the file, the merge may be in one replica only.
  def test_a_merge_before_an_error_is_not_confirmed
    merged = {outcome: "error", merged: ["a", "b"]}

    assert_equal ["  merge not confirmed: a", "  merge not confirmed: b", "  error: Unison aborted"],
      report(entry(2, **merged, errors: [[nil, "Unison aborted"]])).drop(1)
    assert_equal ["  merge not confirmed: a", "  merged: b", "  error: a: failed"],
      report(entry(2, **merged, errors: [["a", "failed"]])).drop(1)
  end
end
