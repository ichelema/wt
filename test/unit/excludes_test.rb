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

  def test_missing_lists_the_patterns_the_file_does_not_contain
    assert_equal ["/CLAUDE.md", "/memory"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])

    Wt::Excludes.add(@file, %w[memory])

    assert_equal ["/CLAUDE.md"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])
    # An unanchored pattern is a different, wider exclusion: wt still asks for its own line.
    File.write(@file, "CLAUDE.md\n", mode: "a")
    assert_equal ["/CLAUDE.md"], Wt::Excludes.missing(@file, %w[CLAUDE.md memory])
  end
end
