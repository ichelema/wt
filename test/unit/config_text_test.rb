# frozen_string_literal: true

require "test_helper"

# The text of config.yml after wt track and wt untrack (ICH-803): one line more or less, every other byte
# as it was, and an error for a list that wt does not know how to change.
class ConfigTextTest < Minitest::Test
  TEXT = <<~YAML
    # my configuration
    version: 1
    paths: # shared
      - CLAUDE.md
      # the documents
      - docs   # keep
      - "memory/"

    max_passes: 3 # few
  YAML

  def text(bytes) = Wt::ConfigText.new(bytes, "config.yml")

  def paths(bytes) = Wt::Config.parse(bytes, "config.yml").paths

  def test_add_puts_the_path_after_the_last_one
    assert_equal TEXT.sub("  - \"memory/\"\n", "  - \"memory/\"\n  - notes\n"), text(TEXT).add("notes").force_encoding("UTF-8")
    assert_equal "paths:\n- a\n- b\nversion: 1\n", text("paths:\n- a\nversion: 1\n").add("b")
    # No end at the last line, and the ends of Windows.
    assert_equal "version: 1\npaths:\n  - a\n  - b\n", text("version: 1\npaths:\n  - a").add("b")
    assert_equal "paths:\r\n  - a\r\n  - b\r\nversion: 1\r\n", text("paths:\r\n  - a\r\nversion: 1\r\n").add("b")
  end

  def test_remove_takes_out_the_line_of_the_path_and_the_ones_inside_it
    assert_equal TEXT.sub("  - docs   # keep\n", ""), text(TEXT).remove("docs").force_encoding("UTF-8")
    assert_equal TEXT.sub("  - \"memory/\"\n", ""), text(TEXT).remove("memory").force_encoding("UTF-8")
    assert_equal "version: 1\npaths:\n- a\n", text("version: 1\npaths:\n- m/x\n- ./m\n- a\n- m/y/\n").remove("m")
  end

  def test_add_takes_the_place_of_the_paths_inside_it
    assert_equal "version: 1\npaths:\n- a\n- \".claude\"\n", text("version: 1\npaths:\n- .claude/skills\n- a\n- .claude/rules\n").add(".claude")
    assert_equal "version: 1\npaths:\n- m\n", text("version: 1\npaths:\n- m/x\n").add("m")
  end

  # Every name reads back as it is, whatever YAML makes of it.
  def test_names_that_need_quotes
    ["a: b", "#x", "- x", "yes", "123", "1.5", "~", "*a", "&a", "!x", "[a]", "{a}", "a'b\"c", " lead", "trail ", "docs è", "日本", "a\tb", "a\\b", "%x", "@x",
      "`x", "null", "2026-12-22", "<<", "=", "a #b", "#{"x" * 90} #{"y" * 90}", "\u2028x", "\u0085"].each do |name|
      added = text("version: 1\npaths:\n  - a\n").add(name)

      assert_equal ["a", name], paths(added), name.inspect
      assert_equal 4, added.count("\n"), name.inspect
      assert_equal ["a"], paths(text(added).remove(name)), name.inspect
    end
  end

  def test_a_byte_order_mark_and_bytes_in_comments_stay
    bytes = "\xEF\xBB\xBFversion: 1\npaths:\n- a # è\n".b

    assert_equal bytes + "- b\n".b, text(bytes).add("b")
  end

  def test_a_form_that_wt_cannot_change
    changes = [[:add, "c"], [:remove, "b"]]
    ["version: 1\npaths: [a, b]\n", "version: 1\npaths: [\n  a,\n  b\n]\n", "version: 1\npaths:\n  -\n    a\n  - b\n", "version: 1\npaths:\n  - >-\n    a\n  - b\n",
      "version: 1\npaths: [a,\n  b]\n", "version: 1\n# x\r# y\npaths:\n- a\n- b\n", "\uFEFFversion: 1\npaths:\n- a\n- b\n".encode("UTF-16LE")].each do |bytes|
      changes.each do |change|
        error = assert_raises(Wt::Error, bytes.inspect) { text(bytes).public_send(*change) }

        assert_equal "wt can change the list of paths of config.yml only when each path is on a line of its own: run 'wt config edit'", error.message
      end
    end
  end

  # YAML ends a line also at these characters: below the list they change nothing for wt, above it or in it
  # the lines of YAML are not the ones that wt would change.
  def test_an_unusual_line_break_matters_only_up_to_the_last_path
    ["\r", "\u0085", "\u2028", "\u2029"].each do |line_break|
      tail = "version: 1#{line_break}auto_merge_text: false\n# x#{line_break}# y\n"

      assert_equal "paths:\n  - a\n  - b\n  - c\n#{tail}".b, text("paths:\n  - a\n  - b\n#{tail}").add("c"), line_break.inspect
      assert_equal "paths:\n  - a\n#{tail}".b, text("paths:\n  - a\n  - b\n#{tail}").remove("b"), line_break.inspect
      ["version: 1\n# x#{line_break}# y\npaths:\n- a\n- b\n", "version: 1\npaths:\n- a # x#{line_break}- b\n", "version: 1\npaths:\n- a\n- b # x#{line_break}max_passes: 3\n"].each do |bytes|
        assert_raises(Wt::Error, bytes.inspect) { text(bytes).add("c") }
      end
    end
  end

  # The last protection: a result that does not read as the list that wt wants is never written.
  def test_a_result_that_reads_as_another_list
    wrong = text("version: 1\npaths:\n- a\n")
    wrong.define_singleton_method(:scalar) { |_| "other" }

    assert_match(/\Awt can change the list of paths/, assert_raises(Wt::Error) { wrong.add("b") }.message)
  end

  def test_a_configuration_that_is_not_valid
    assert_raises(Wt::Error) { text("version: 2\npaths:\n- a\n") }
  end
end
