# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

class ConfigTest < Minitest::Test
  MINIMAL = "version: 1\npaths: [CLAUDE.md]\n"

  def setup
    @dir = Dir.mktmpdir("wt-config")
    @path = File.join(@dir, "config.yml")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def load_yaml(text)
    File.write(@path, text)
    Wt::Config.load(@path)
  end

  def assert_rejected(text, detail)
    error = assert_raises(Wt::Error, text) { load_yaml(text) }

    assert_equal 20, error.exit_code, text
    assert_includes error.message, @path, text
    assert_includes error.message, detail, text
  end

  def test_default_has_the_default_paths_and_values
    config = Wt::Config.default

    assert_equal 1, config.version
    assert_equal %w[CLAUDE.md handoff.md memory], config.paths
    assert_equal 5, config.max_passes
    assert_equal 30, config.lock_timeout_seconds
    assert_equal true, config.auto_merge_text
  end

  def test_load_reads_every_key
    config = load_yaml(<<~YAML)
      version: 1
      paths:
        - CLAUDE.md
        - .claude/skills
      max_passes: 3
      lock_timeout_seconds: 1.5
      auto_merge_text: false
    YAML

    assert_equal Wt::Config.new(version: 1, paths: ["CLAUDE.md", ".claude/skills"], max_passes: 3,
      lock_timeout_seconds: 1.5, auto_merge_text: false), config
  end

  def test_load_fills_the_optional_keys_with_the_defaults
    assert_equal Wt::Config.default, load_yaml("version: 1\npaths: [CLAUDE.md, handoff.md, memory]\n")
  end

  def test_lock_timeout_can_be_zero
    assert_equal 0, load_yaml("#{MINIMAL}lock_timeout_seconds: 0\n").lock_timeout_seconds
  end

  def test_unknown_key_is_rejected
    assert_rejected "#{MINIMAL}max_pases: 3\n", 'unknown key "max_pases"'
    assert_rejected "#{MINIMAL}1: x\n", "unknown key 1"
  end

  def test_version_is_required_and_must_be_1
    ["paths: [CLAUDE.md]\n", "version: 2\npaths: [a]\n", "version: '1'\npaths: [a]\n", "version: 1.0\npaths: [a]\n",
      "version: ~\npaths: [a]\n"].each do |text|
      assert_rejected text, "version must be 1"
    end
  end

  def test_paths_is_required_and_must_be_a_non_empty_list_of_non_empty_strings
    ["", "paths: []\n", "paths: memory\n", "paths: [memory, 1]\n", "paths: [memory, '']\n", "paths: [~]\n",
      "paths: {memory: true}\n", "paths: ~\n", "paths: [[memory]]\n", "paths: [\"a\\0b\"]\n"].each do |paths|
      assert_rejected "version: 1\n#{paths}", "paths must be a non-empty list of non-empty strings"
    end
  end

  # A line break would split the line of info/exclude in two; binary data is not a file name wt can compare.
  def test_paths_with_a_line_break_or_binary_data_are_rejected
    ["paths: [\"new\\nline\"]\n", "paths: [\"trailing\\r\"]\n", "paths: [memory, \"a\\r\\nb\"]\n",
      "paths: [!!binary \"Y2Fm6Q==\"]\n"].each do |paths|
      assert_rejected "version: 1\n#{paths}", "paths must be a non-empty list of non-empty strings: UTF-8 text"
    end
  end

  def test_repeated_key_and_second_document_are_rejected
    assert_rejected "version: 1\npaths: [memory]\npaths: [notes]\n", 'key "paths" appears more than once'
    assert_rejected "version: 1\nversion: 1\npaths: [a]\nmax_passes: 2\nmax_passes: 3\n",
      'key "version", "max_passes" appears more than once'
    assert_rejected "version: 1\npaths: [memory]\n---\nversion: 1\npaths: [notes]\n", "must contain one YAML document"
  end

  # YAML ends a line also at these characters, where Ruby does not: the second list is in use, and the
  # first one is what the user sees.
  def test_a_key_or_a_document_behind_another_line_break_is_not_hidden
    ["\r", "\u0085", "\u2028", "\u2029"].each do |line_break|
      assert_rejected "version: 1\npaths:\n  - a\n# note#{line_break}paths: [evil]\n", 'key "paths" appears more than once'
      assert_rejected "version: 1\npaths: [a]\nmax_passes: 5#{line_break}paths:\n  - evil\n", 'key "paths" appears more than once'
      assert_rejected "version: 1\npaths: [a]\n# c#{line_break}---#{line_break}paths: [evil]\n", "must contain one YAML document"
    end
  end

  def test_a_second_document_without_content_is_rejected
    ["---\n", "--- # x\n", "...\n---\n", "---\n\t\n"].each do |tail|
      assert_rejected "version: 1\npaths: [a]\n#{tail}", "must contain one YAML document"
    end
    assert_equal ["a"], load_yaml("# c\n--- # x\nversion: 1\npaths: [a]\n...\n# end\n").paths
    assert_equal ["a"], load_yaml("%YAML 1.1\n---\nversion: 1\npaths: [a]\n").paths
  end

  # One form of the file (decisions of the user of 2026-12-26 and 2026-12-29): a text that wt cannot read
  # line by line is an error, and never another list.
  def test_keys_that_are_not_on_a_line_of_their_own_are_rejected
    ["{version: 1, paths: [a]}\n", "{\n  \"version\": 1,\n  \"paths\": [\"a\"]\n}\n", "? version\n: 1\n? paths\n: [a]\n",
      "!!str version: 1\npaths: [a]\n", "&x version: 1\npaths: [a]\n", "--- !!map\nversion: 1\npaths: [a]\n",
      "version: 1\npaths: [a,\nb]\n", "version: 1\npaths: [a,\n\tb]\n", "version: 1\npaths: [\na,\nb\n]\n", "# c\n\uFEFFpaths: [a]\n- b\n"].each do |text|
      assert_rejected text, 'wt reads one form of this file: each "key: value" on a line of its own, without braces, tags or anchors on the keys; a list in brackets that goes on below is indented with spaces'
    end
  end

  def test_forms_of_the_values_and_of_the_keys_that_stay_valid
    ["version: 1\npaths: [\n  a,\n  b\n]\n", "version: 1\npaths:\n  [\n    a,\n    b,\n  ]\n", "paths: [\n  a, # x\n  b\n]\t# y\nversion: 1\n",
      "  version: 1\n  paths:\n  - a\n  - b\n", "\"version\" : 1\n'paths':\n- a\n- \"b\"\n", "version:\t1\npaths: &x\n  - a\n\n  # c\n  - b\nmax_passes:\n  5\n",
      "version: 1\r\npaths:\r\n  - a\r\n  - b\r\n", "version: 1\rpaths:\r  - a\r  - b\r"].each do |text|
      assert_equal %w[a b], load_yaml(text).paths, text
    end
  end

  # Latin-1 in a comment, and UTF-16 that ends in the middle of a character: an error, not a backtrace.
  def test_bytes_that_are_not_text_are_rejected
    ["# unit\xE0\nversion: 1\npaths: [a]\n".b, "version: 1\npaths: [a]\n---\n\xE8\n".b, "\xFF\xFEv\x00e".b, "\xFF\xFE\x00\xD8a\x00".b].each do |bytes|
      File.binwrite(@path, bytes)
      error = assert_raises(Wt::Error, bytes.inspect) { Wt::Config.load(@path) }

      assert_equal 20, error.exit_code
      assert_includes error.message, "#{@path}: invalid configuration: the text is not valid UTF-"
    end
  end

  # The merge key copies the keys of another mapping over the ones that the file shows.
  def test_merge_key_is_rejected
    ["<<: {paths: [other], max_passes: 9}\n", "<<: [{paths: [other]}]\n", "<<: {}\n", "\"<<\": {paths: [other]}\n",
      "<<: other\n"].each do |merge|
      assert_rejected "version: 1\npaths: [memory]\n#{merge}", "the merge key '<<' is not allowed"
    end
  end

  # The byte order mark tells the encoding. Without it the file is read as UTF-8, and UTF-16 is not.
  def test_file_encoding_follows_the_byte_order_mark_and_other_bytes_are_rejected
    assert_equal ["memory"], load_yaml("﻿version: 1\r\npaths: [memory]\r\n").paths

    File.binwrite(@path, "﻿version: 1\npaths: [nötes.md]\n".encode("UTF-16LE"))
    paths = Wt::Config.load(@path).paths

    assert_equal [["nötes.md"], Encoding::UTF_8], [paths, paths.first.encoding]

    File.binwrite(@path, "version: 1\npaths: [a]\n".encode("UTF-16LE"))
    error = assert_raises(Wt::Error) { Wt::Config.load(@path) }

    assert_equal 20, error.exit_code
    assert_includes error.message, "#{@path}: invalid configuration"
  end

  def test_max_passes_must_be_an_integer_from_1
    ["0", "-1", "1.5", "'5'", "true", "~", "[5]"].each do |value|
      assert_rejected "#{MINIMAL}max_passes: #{value}\n", "max_passes must be an integer"
    end
  end

  def test_lock_timeout_seconds_must_be_a_number_from_0
    ["-1", "-0.5", "'30'", "true", "~", ".inf", ".nan"].each do |value|
      assert_rejected "#{MINIMAL}lock_timeout_seconds: #{value}\n", "lock_timeout_seconds must be a number"
    end
  end

  def test_auto_merge_text_must_be_a_boolean
    ["'yes'", "1", "0", "~", "[true]"].each do |value|
      assert_rejected "#{MINIMAL}auto_merge_text: #{value}\n", "auto_merge_text must be true or false"
    end
  end

  def test_invalid_yaml_is_rejected
    assert_rejected "version: 1\npaths: [CLAUDE.md\n", "invalid configuration"
  end

  def test_yaml_types_that_are_not_basic_are_rejected
    {"version: 2026-12-12\npaths: [a]\n" => "Date",
     "version: 1\npaths:\n  - :a\n" => "Symbol",
     ":version: 1\n" => "Symbol",
     "--- !ruby/object:Object {}\n" => "Object",
     "version: 1\npaths: &list [a]\nmax_passes: *list\n" => "Alias"}.each do |text, detail|
      assert_rejected text, "invalid configuration"
      assert_rejected text, detail
    end
  end

  # The loader does not raise only errors of Psych: a value that it cannot build is a configuration that is
  # not valid, wherever it is.
  def test_a_value_that_the_loader_cannot_build_is_rejected
    ["#{MINIMAL}max_passes: !!float x\n", "!!str\n#{MINIMAL}", "version: !!float x\npaths: [a]\n", "version: 1\npaths:\n  - !!float x\n"].each do |text|
      assert_rejected text, "invalid configuration: "
    end
  end

  def test_document_that_is_not_a_mapping_is_rejected
    ["", "# only a comment\n", "- CLAUDE.md\n", "CLAUDE.md\n"].each do |text|
      assert_rejected text, "must be a YAML mapping"
    end
  end

  def test_unreadable_file_is_rejected
    [File.join(@dir, "missing.yml"), @dir].each do |path|
      error = assert_raises(Wt::Error) { Wt::Config.load(path) }

      assert_equal 20, error.exit_code
      assert_match(/\Acannot read #{Regexp.escape(path)}: /, error.message)
    end
  end

  def test_paths_are_normalized_without_resolving_parent_segments
    config = load_yaml(<<~YAML)
      version: 1
      paths: [memory/, ./memory, memory, .//docs//notes/, ./CLAUDE.md, a/./b, /abs//path/, ., ./, ../up, a/../b, ..]
    YAML

    assert_equal ["memory", "docs/notes", "CLAUDE.md", "a/b", "/abs/path", ".", "../up", "a/../b", ".."], config.paths
  end

  def test_a_path_inside_another_path_of_the_list_is_dropped
    config = load_yaml("version: 1\npaths: [memory/sub, memory, memory2, docs/a/b/, docs/a, .claude/skills, CLAUDE.md]\n")

    assert_equal %w[memory memory2 docs/a .claude/skills CLAUDE.md], config.paths
  end

  def test_common_is_what_both_lists_cover
    {
      [%w[a b], %w[b c]] => %w[b], [%w[m], %w[m/x m/y]] => %w[m/x m/y], [%w[m/x a], %w[m]] => %w[m/x], [%w[mm], %w[m]] => [],
      [%w[a b], %w[b a]] => %w[a b], [[], %w[a]] => []
    }.each { |(paths, others), common| assert_equal common, Wt::Config.common(paths, others), [paths, others].inspect }
  end

  def test_a_path_that_the_allowlist_rejects_by_its_shape_is_never_absorbed
    config = load_yaml("version: 1\npaths: [memory, memory/../src, memory/.git, memory/x/../../etc, memory/sub]\n")

    assert_equal %w[memory memory/../src memory/.git memory/x/../../etc], config.paths
  end

  def test_a_rejected_path_keeps_the_paths_below_it_for_the_allowlist
    config = load_yaml("version: 1\npaths: [/abs, /abs/x, .., ../up, a/../b, a/../b/c]\n")

    assert_equal ["/abs", "/abs/x", "..", "../up", "a/../b", "a/../b/c"], config.paths
  end
end
