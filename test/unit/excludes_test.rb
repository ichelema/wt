# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class ExcludesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir("wt-excludes")
    @file = File.join(@dir, "info", "exclude")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_pattern_is_anchored_to_the_root_and_escapes_glob_characters
    assert_equal "/memory", Wt::Excludes.pattern("memory")
    assert_equal "/.claude/skills", Wt::Excludes.pattern(".claude/skills")
    assert_equal '/a\*b\?\[c]\\\\d', Wt::Excludes.pattern('a*b?[c]\d')
    assert_equal '/two words\ \ ', Wt::Excludes.pattern("two words  ")
  end

  def test_add_creates_the_file_when_it_is_missing
    assert_equal ["/CLAUDE.md", "/memory"], Wt::Excludes.add(@file, %w[CLAUDE.md memory])
    assert_equal "/CLAUDE.md\n/memory\n", File.read(@file)
  end

  def test_add_keeps_the_existing_lines_and_adds_no_duplicate
    FileUtils.mkdir_p(File.dirname(@file))
    File.write(@file, "# local rules\n*.log\n/memory\n")

    assert_equal ["/CLAUDE.md"], Wt::Excludes.add(@file, %w[CLAUDE.md memory])
    assert_equal [], Wt::Excludes.add(@file, %w[CLAUDE.md memory])
    assert_equal "# local rules\n*.log\n/memory\n/CLAUDE.md\n", File.read(@file)
  end

  def test_add_starts_a_new_line_when_the_file_does_not_end_with_one
    FileUtils.mkdir_p(File.dirname(@file))
    File.write(@file, "*.log")

    Wt::Excludes.add(@file, %w[memory])

    assert_equal "*.log\n/memory\n", File.read(@file)
  end

  def test_update_creates_the_block_at_the_end_and_a_second_run_changes_nothing
    write("*.log")

    plan = Wt::Excludes.update(@file, %w[CLAUDE.md memory])

    assert_equal [%w[/CLAUDE.md /memory], [], true], [plan.added, plan.removed, plan.changed]
    assert_equal "*.log\n#{block("/CLAUDE.md", "/memory")}", File.binread(@file)
    inode = File.stat(@file).ino
    refute Wt::Excludes.update(@file, %w[CLAUDE.md memory]).changed
    assert_equal inode, File.stat(@file).ino
  end

  def test_update_keeps_the_place_of_the_patterns_and_adds_the_new_ones_at_the_end_of_the_block
    write("a\n#{block("/memory", "/old", "/CLAUDE.md", "/memory")}b\n")

    plan = Wt::Excludes.update(@file, %w[CLAUDE.md notes.md memory])

    assert_equal [["/notes.md"], %w[/old /memory]], [plan.added, plan.removed]
    assert_equal "a\n#{block("/memory", "/CLAUDE.md", "/notes.md")}b\n", File.binread(@file)
    # Another order of the paths in config.yml does not rewrite the file.
    refute Wt::Excludes.plan(@file, %w[memory notes.md CLAUDE.md]).changed
  end

  # Every line that leaves the block is removed, also a duplicate and a pattern that a line of the user
  # keeps: wt doctor names them all; wt init asks Git which paths it shows again.
  def test_duplicates_and_patterns_that_a_line_of_the_user_keeps_are_removed_from_the_block
    write("#{block("/memory", "/memory", "/old", "/CLAUDE.md")}/CLAUDE.md\n")

    plan = Wt::Excludes.update(@file, %w[memory])

    assert_equal %w[/memory /old /CLAUDE.md], plan.removed
    assert_equal "#{block("/memory")}/CLAUDE.md\n", File.binread(@file)
  end

  def test_path_is_the_path_of_a_pattern
    ["memory", ".claude/skills", 'a*b?[c]\\d', "two words  ", "nötes.md"].each do |path|
      assert_equal path, Wt::Excludes.path(Wt::Excludes.pattern(path))
    end
  end

  def test_a_pattern_that_a_line_of_the_user_has_does_not_enter_the_block
    write("#{block("/memory")}/notes.md\n")

    plan = Wt::Excludes.update(@file, %w[memory notes.md])

    refute plan.changed
    assert_empty plan.added
  end

  def test_the_block_stays_when_it_is_empty
    write("#{block("/memory")}/CLAUDE.md\n")

    Wt::Excludes.update(@file, %w[CLAUDE.md])

    assert_equal "#{block}/CLAUDE.md\n", File.binread(@file)
    # The block is there: a default pattern of the user is not adopted again.
    write("#{block}/CLAUDE.md\n/memory\n")
    refute Wt::Excludes.plan(@file, %w[CLAUDE.md]).changed
  end

  # A file whose two markers the user deleted is a file that wt never adopted: a line of the user equal
  # to a default pattern that is not shared leaves (limit accepted by the user on 2026-12-20).
  def test_a_block_without_both_markers_is_adopted_again
    write("/CLAUDE.md\n/memory\n")

    plan = Wt::Excludes.update(@file, %w[CLAUDE.md])

    assert_equal ["/memory"], plan.removed
    assert_equal block("/CLAUDE.md"), File.binread(@file)
  end

  # Git reads a line without its carriage return, and skips a byte order mark (E55): the markers and
  # the patterns are still found, and lines kept in the block keep their bytes.
  def test_carriage_returns_and_a_byte_order_mark_do_not_hide_the_block
    write("\xEF\xBB\xBF# BEGIN wt-sync: lines rewritten by wt init\r\n/memory\r\n# END wt-sync\r\n")

    refute Wt::Excludes.plan(@file, %w[memory]).changed

    Wt::Excludes.update(@file, %w[memory CLAUDE.md])

    assert_equal "\xEF\xBB\xBF# BEGIN wt-sync: lines rewritten by wt init\r\n/memory\r\n/CLAUDE.md\n# END wt-sync\r\n".b,
      File.binread(@file)
  end

  def test_lines_that_are_not_utf8_and_patterns_that_are_not_ascii_are_compared_as_bytes
    write("caf\xE9\n# BEGIN wt-sync: lines rewritten by wt init\n/nötes.md\n/old\xFF\n# END wt-sync\nend\xFE")

    plan = Wt::Excludes.update(@file, %w[nötes.md])

    assert_equal [[], ["/old\xFF".dup.force_encoding(Encoding::UTF_8)]], [plan.added, plan.removed]
    assert_equal Encoding::UTF_8, plan.removed.first.encoding
    assert_equal "caf\xE9\n#{block("/nötes.md")}end\xFE".b, File.binread(@file)
  end

  def test_adoption_starts_a_new_line_when_the_file_does_not_end_with_one
    write("/memory\n*.log")

    plan = Wt::Excludes.update(@file, %w[CLAUDE.md])

    assert_equal [["/CLAUDE.md"], ["/memory"]], [plan.added, plan.removed]
    assert_equal "*.log\n#{block("/CLAUDE.md")}", File.binread(@file)
  end

  def test_markers_that_are_not_one_begin_line_then_one_end_line_raise
    [
      "# BEGIN wt-sync: lines rewritten by wt init\n",
      "# END wt-sync\n",
      "# END wt-sync\n# BEGIN wt-sync: lines rewritten by wt init\n",
      block("/a") + block("/b")
    ].each do |text|
      write(text)

      error = assert_raises(Wt::Error) { Wt::Excludes.update(@file, %w[memory]) }
      assert_match(/fix the file by hand\z/, error.message)
      assert_equal text, File.binread(@file)
    end
  end

  # A marker after a space is a pattern for Git (E55): it is a line of the user.
  def test_a_marker_after_a_space_is_a_line_of_the_user
    write(" # END wt-sync\n")

    Wt::Excludes.update(@file, %w[memory])

    assert_equal " # END wt-sync\n#{block("/memory")}", File.binread(@file)
  end

  def test_a_symbolic_link_stays_a_link_and_its_target_keeps_its_mode
    target = File.join(@dir, "shared-exclude")
    File.write(target, "*.log\n")
    File.chmod(0o640, target)
    FileUtils.mkdir_p(File.dirname(@file))
    File.symlink(target, @file)

    Wt::Excludes.update(@file, %w[memory])

    assert File.symlink?(@file)
    assert_equal "*.log\n#{block("/memory")}", File.read(target)
    assert_equal 0o640, File.stat(target).mode & 0o777
    assert_equal ["exclude"], Dir.children(File.dirname(@file))
  end

  def test_a_read_only_file_or_a_link_to_a_missing_file_is_refused
    write("*.log\n")
    File.chmod(0o444, @file)

    error = assert_raises(Wt::Error) { Wt::Excludes.update(@file, %w[memory]) }
    assert_equal "#{@file} is not writable", error.message
    assert_equal "*.log\n", File.read(@file)

    File.delete(@file)
    File.symlink(File.join(@dir, "missing"), @file)

    error = assert_raises(Wt::Error) { Wt::Excludes.update(@file, %w[memory]) }
    assert_equal "#{@file} is a symbolic link to a missing file", error.message
  end

  # wt hooks install --local appends without the lock: a line added while wt init writes is read again
  # and kept.
  def test_a_line_added_while_wt_writes_is_kept
    write("*.log\n")
    replace = Wt::AtomicFile.method(:replace)
    calls = 0
    racing = lambda do |file, target, text, &check|
      calls += 1
      File.write(@file, "/.claude/settings.local.json\n", mode: "a") if calls == 1
      replace.call(file, target, text, &check)
    end

    with_replace(racing) { Wt::Excludes.update(@file, %w[memory]) }

    assert_equal 2, calls
    assert_equal "*.log\n/.claude/settings.local.json\n#{block("/memory")}", File.read(@file)
    assert_equal ["exclude"], Dir.children(File.dirname(@file))
  end

  def test_a_file_that_keeps_changing_while_wt_writes_is_an_error
    write("*.log\n")

    error = with_replace(->(*) { false }) do
      assert_raises(Wt::Error) { Wt::Excludes.update(@file, %w[memory]) }
    end

    assert_equal "#{@file} changed while wt wrote it: run 'wt init' again", error.message
    assert_equal "*.log\n", File.read(@file)
  end

  def test_missing_lists_the_patterns_the_file_does_not_contain
    assert_equal ["/CLAUDE.md", "/memory"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])

    Wt::Excludes.add(@file, %w[memory])

    assert_equal ["/CLAUDE.md"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])
    # An unanchored pattern is a different, wider exclusion: wt still asks for its own line.
    File.write(@file, "CLAUDE.md\n", mode: "a")
    assert_equal ["/CLAUDE.md"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])
  end

  private

  # Minitest 6 has no stub: AtomicFile.replace is replaced for the block, then restored.
  def with_replace(implementation)
    original = Wt::AtomicFile.method(:replace)
    Wt::AtomicFile.define_singleton_method(:replace) { |*args, &check| implementation.call(*args, &check) }
    yield
  ensure
    Wt::AtomicFile.define_singleton_method(:replace, original)
  end

  def write(text)
    FileUtils.mkdir_p(File.dirname(@file))
    File.binwrite(@file, text)
  end

  def block(*patterns) = ["# BEGIN wt-sync: lines rewritten by wt init", *patterns, "# END wt-sync"].map { "#{it}\n" }.join
end
