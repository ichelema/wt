# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# `wt hooks install [--local]` (T36; WT_PLAN.md, section 9; decisions of the user of 2026-12-18): the
# real exe/wt in the clean environment of WtCommand, whose HOME is the one of the sandbox.
class HooksInstallTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /

  # The group that wt appends for each event.
  GROUPS = {
    "SessionStart" => {"hooks" => [{"type" => "command", "command" => "wt hook session-start"}]},
    "PreToolUse" => {"matcher" => "Bash", "hooks" => [{"type" => "command", "command" => "wt hook pre-tool-use"}]},
    "Stop" => {"hooks" => [{"type" => "command", "command" => "wt hook stop"}]}
  }.freeze

  ALL_ADDED = GROUPS.to_h { |event, group| [event, [group]] }.freeze

  # The settings of a real user: other keys, and other hooks on the same events and on another one.
  KITTY = {"type" => "command", "command" => "~/.claude/hooks/kitty-status.sh"}.freeze
  REAL = {
    "hooks" => {
      "SessionStart" => [{"hooks" => [KITTY]}],
      "PreToolUse" => [{"matcher" => "AskUserQuestion", "hooks" => [KITTY]}],
      "Stop" => [{"hooks" => [KITTY.merge("timeout" => 5)]}],
      "Notification" => [{"matcher" => "permission_prompt", "hooks" => [KITTY]}]
    },
    "model" => "x",
    "permissions" => {"allow" => ["Bash(git status)"]}
  }.freeze

  def setup
    @settings = File.join(home, ".claude", "settings.json")
  end

  def install(*args, dir: sandbox, env: {}) = wt("hooks", "install", *args, dir:, env:)

  # The output of wt hooks install, with +states+ in the order of the hooks.
  def report(file, states = %w[added added added], *lines)
    first = states.include?("added") ? "Wrote #{file}" : "#{file} already runs the hooks of wt: nothing to write"
    [first, *GROUPS.keys.zip(states).map { |event, state| "  #{event}: #{state}" }, *lines].map { "#{it}\n" }.join
  end

  def present_report(file, *lines) = report(file, %w[already\ present] * 3, *lines)

  def settings(file = @settings) = JSON.parse(File.read(file))

  # Bytes, inode and modification time: a rewrite with a rename changes the inode.
  def fingerprint(file)
    stat = File.stat(file)
    [File.binread(file), stat.ino, stat.mtime]
  end

  def assert_installed_twice(file, dir:, args: [], first: report(file), lines: [])
    assert_equal [0, first + lines.map { "#{it}\n" }.join, ""], install(*args, dir:)
    before = fingerprint(file)

    assert_equal [0, present_report(file), ""], install(*args, dir:)
    assert_equal before, fingerprint(file)
  end

  def test_t36_global_install_writes_the_three_hooks_once
    assert_installed_twice(@settings, dir: sandbox)
    assert_equal({"hooks" => ALL_ADDED}, settings)
    assert_equal "#{JSON.pretty_generate("hooks" => ALL_ADDED)}\n", File.read(@settings)
    assert_equal ["settings.json"], Dir.children(File.dirname(@settings))
  end

  def test_t36_local_install_writes_the_three_hooks_once_and_hides_the_file_from_git_status
    main = create_repo
    local = File.join(main, ".claude", "settings.local.json")
    exclude = File.join(main, ".git", "info", "exclude")

    assert_installed_twice(local, dir: main, args: ["--local"],
      lines: ["Added /.claude/settings.local.json to #{exclude}: git status does not show it"])
    assert_equal({"hooks" => ALL_ADDED}, settings(local))
    assert_equal 1, File.readlines(exclude, chomp: true).count("/.claude/settings.local.json")
    assert_equal "", git(main, "status", "--porcelain", "--untracked-files=all")
    refute_path_exists @settings
  end

  def test_t36_local_install_keeps_existing_hooks_and_adds_no_duplicate
    main = create_repo
    local = File.join(main, ".claude", "settings.local.json")
    exclude = File.join(main, ".git", "info", "exclude")
    write_file(main, ".claude/settings.local.json", JSON.generate(REAL))
    expected = JSON.parse(JSON.generate(REAL))
    GROUPS.each { |event, group| expected["hooks"][event] << group }

    assert_installed_twice(local, dir: main, args: ["--local"],
      lines: ["Added /.claude/settings.local.json to #{exclude}: git status does not show it"])
    assert_equal "#{JSON.pretty_generate(expected)}\n", File.read(local)
    assert_equal expected, settings(local)
  end

  # T36: the hooks of wt already in the file stay as they are, the missing one is added once.
  def test_t36_hooks_already_present_are_kept_and_not_duplicated
    present = {
      "SessionStart" => [{"matcher" => "*", "hooks" => [{"type" => "command", "command" => "wt hook session-start", "timeout" => 30}]}],
      "PreToolUse" => [GROUPS["PreToolUse"]]
    }
    write_file(home, ".claude/settings.json", JSON.generate("hooks" => present))

    assert_installed_twice(@settings, dir: sandbox, first: report(@settings, ["already present", "already present", "added"]))
    assert_equal({"hooks" => present.merge("Stop" => [GROUPS["Stop"]])}, settings)
  end

  def test_other_keys_and_hooks_of_a_real_file_are_kept
    write_file(home, ".claude/settings.json", JSON.generate(REAL))
    expected = JSON.parse(JSON.generate(REAL))
    GROUPS.each { |event, group| expected["hooks"][event] << group }

    assert_installed_twice(@settings, dir: sandbox)
    assert_equal "#{JSON.pretty_generate(expected)}\n", File.read(@settings)
  end

  # Decision of the user of 2026-12-18: the exact command, in a group whose matcher covers the event.
  RULE = {
    ["PreToolUse", {"matcher" => "Bash"}] => true,
    ["PreToolUse", {}] => true,
    ["PreToolUse", {"matcher" => ""}] => true,
    ["PreToolUse", {"matcher" => "*"}] => true,
    ["PreToolUse", {"matcher" => "Bash|Edit"}] => true,
    ["PreToolUse", {"matcher" => "Edit, Bash"}] => true,
    ["PreToolUse", {"matcher" => "Edit,Bash"}] => true,
    ["PreToolUse", {"matcher" => "Edit"}] => false,
    ["PreToolUse", {"matcher" => "Bashful"}] => false,
    # A regular expression of JavaScript: wt does not evaluate it.
    ["PreToolUse", {"matcher" => "Ba.*"}] => false,
    ["PreToolUse", {"matcher" => "^Bash$"}] => false,
    ["PreToolUse", {"matcher" => "Bash|mcp__.*"}] => false,
    ["PreToolUse", {"matcher" => "Bash"}, {"timeout" => 5, "async" => false}] => true,
    ["PreToolUse", {"matcher" => "Bash"}, {"command" => "  wt hook pre-tool-use\n"}] => true,
    ["PreToolUse", {"matcher" => "Bash"}, {"command" => "/x/bin/wt hook pre-tool-use"}] => false,
    ["PreToolUse", {"matcher" => "Bash"}, {"command" => "wt hook pre-tool-use || true"}] => false,
    ["PreToolUse", {"matcher" => "Bash"}, {"command" => "wt", "args" => %w[hook pre-tool-use]}] => false,
    ["PreToolUse", {"matcher" => "Bash"}, {"type" => "prompt"}] => false,
    ["SessionStart", {}] => true,
    ["SessionStart", {"matcher" => "*"}] => true,
    ["SessionStart", {"matcher" => "compact"}] => false,
    ["SessionStart", {"matcher" => "Bash"}] => false,
    ["Stop", {"matcher" => ""}] => true
  }.freeze

  def test_rule_already_present
    RULE.each do |(event, matcher, entry), present|
      command = GROUPS[event]["hooks"][0]
      group = matcher.merge("hooks" => [command.merge(entry || {})])
      File.delete(@settings) if File.exist?(@settings)
      write_file(home, ".claude/settings.json", JSON.generate("hooks" => {event => [group]}))
      case_name = [event, group].inspect

      code, out, err = install

      assert_equal [0, ""], [code, err], case_name
      assert_includes out, "  #{event}: #{present ? "already present" : "added"}\n", case_name
      assert_equal (present ? [group] : [group, GROUPS[event]]), settings["hooks"][event], case_name
    end
  end

  def test_claude_config_dir_is_the_folder_of_the_global_file
    config = File.join(sandbox, "config")
    file = File.join(config, "settings.json")

    assert_equal [0, report(file), ""], install(env: {"CLAUDE_CONFIG_DIR" => config})
    assert_equal({"hooks" => ALL_ADDED}, settings(file))
    refute_path_exists File.join(home, ".claude")

    # An empty variable is not set.
    assert_equal [0, report(@settings), ""], install(env: {"CLAUDE_CONFIG_DIR" => ""})
  end

  def test_a_folder_that_is_not_absolute_is_refused
    {{"CLAUDE_CONFIG_DIR" => "config"} => "CLAUDE_CONFIG_DIR is not an absolute path: config",
     {"HOME" => "home"} => "HOME is not an absolute path: home",
     {"HOME" => ""} => "HOME is not set",
     {"HOME" => nil} => "HOME is not set"}.each do |env, message|
      before = snapshot

      code, out, err = install(env:)

      assert_equal [20, ""], [code, out], env.inspect
      assert_match(/\Awt: #{Regexp.escape(message)}.*\n\z/, err, env.inspect)
      assert_equal before, snapshot, env.inspect
    end
  end

  # The global file does not depend on the current directory, nor on a repository.
  def test_global_install_works_in_a_removed_directory_and_in_a_repository
    assert_equal [0, report(@settings), ""], wt_in_a_removed_directory(File.join(sandbox, "gone"), "hooks", "install")

    main = create_repo
    assert_equal [0, present_report(@settings), ""], install(dir: main)
    refute_path_exists File.join(main, ".claude")
  end

  def test_missing_folder_and_file_are_created_with_the_mode_of_the_umask
    {"022" => 0o644, "027" => 0o640}.each do |umask, mode|
      FileUtils.rm_rf(File.join(home, ".claude"))

      assert_equal [0, report(@settings), ""],
        run_clean("/bin/sh", "-c", "umask #{umask} && exec \"$@\"", "sh", *wt_command("hooks", "install"), dir: sandbox)
      assert_equal mode, File.stat(@settings).mode & 0o7777, umask
    end
  end

  def test_the_mode_of_an_existing_file_is_kept
    [0o600, 0o640, 0o664].each do |mode|
      File.chmod(mode, write_file(home, ".claude/settings.json", "{}"))

      assert_equal [0, report(@settings), ""], install
      assert_equal mode, File.stat(@settings).mode & 0o7777
      File.delete(@settings)
    end
  end

  INVALID = {
    "not json" => "is not valid JSON",
    "" => "is not valid JSON",
    "\xEF\xBB\xBF{}" => "is not valid JSON",
    '{"model": "a", "model": "b"}' => "is not valid JSON: duplicate key",
    "#{"[" * 200}#{"]" * 200}" => "is not valid JSON",
    "[]" => ": the settings are not a JSON object",
    '{"hooks": "x"}' => ': "hooks" is not a JSON object',
    '{"hooks": null}' => ': "hooks" is not a JSON object',
    '{"hooks": {"Stop": {}}}' => ': "hooks"."Stop" is not a list',
    '{"hooks": {"PreToolUse": [1]}}' => ': a group of "hooks"."PreToolUse" is not a JSON object with a list in "hooks"',
    '{"hooks": {"SessionStart": [{"hooks": "x"}]}}' => ': a group of "hooks"."SessionStart" is not',
    # JSON reads them, but cannot write them back.
    '{"limit": 1E400}' => ": Infinity not allowed in JSON",
    "{\"name\": \"caf\xE9\"}" => ": source sequence is illegal/malformed utf-8"
  }.freeze

  def test_a_file_that_wt_cannot_read_or_write_back_is_left_as_it_is
    INVALID.each do |content, message|
      File.binwrite(write_file(home, ".claude/settings.json"), content)
      before = snapshot(home)

      code, out, err = install

      assert_equal [20, ""], [code, out], content.inspect
      assert_operator err.b, :start_with?, "wt: ".b, content.inspect
      assert_includes err.b, @settings.b, content.inspect
      assert_includes err.b, message.b, content.inspect
      refute_match BACKTRACE, err.b
      # The same bytes, and no temporary file.
      assert_equal before, snapshot(home), content.inspect
    end
  end

  # Without RubyGems Ruby loads the default gem json 2.18.0, which keeps the last value of a repeated
  # key unless it is told otherwise (memory/ambiente.md).
  def test_a_repeated_key_is_refused_with_the_default_gem_json
    needs_ruby "it chooses the version of the json gem"
    write_file(home, ".claude/settings.json", '{"hooks": {}, "hooks": {"Stop": 1}}')
    before = snapshot(home)

    code, out, err = run_clean(RbConfig.ruby, "--disable-gems", "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "wt"),
      "hooks", "install", dir: sandbox)

    assert_equal [20, "", "wt: #{@settings} is not valid JSON: duplicate key \"hooks\" at line 1 column 1\n"], [code, out, err]
    assert_equal before, snapshot(home)
  end

  # The default gem json 2.18.0 reads comments, json 3 refuses them: the file with comments is refused
  # with both, and a slash inside a string is no comment (finding #1 of the review of PR #13).
  def test_a_file_with_comments_is_refused_with_every_version_of_json
    needs_ruby "it chooses the version of the json gem"
    default_json = [RbConfig.ruby, "--disable-gems", "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "wt"), "hooks", "install"]
    ["{\n  // my permissions\n  \"permissions\": {}\n}\n", "{\"hooks\": {} /* wt */}"].each do |text|
      write_file(home, ".claude/settings.json", text)
      before = snapshot(home)

      [run_clean(*default_json, dir: sandbox), install].each do |code, out, err|
        assert_equal [20, ""], [code, out], text
        assert_match(/\Awt: #{Regexp.escape(@settings)} is not valid JSON: /, err)
        assert_equal before, snapshot(home)
      end
    end

    write_file(home, ".claude/settings.json", '{"url": "https://example.com/a", "note": "/* kept */ // too"}')

    assert_equal 0, run_clean(*default_json, dir: sandbox)[0]
    assert_equal ["https://example.com/a", "/* kept */ // too"], settings.values_at("url", "note")
  end

  # Other events and keys are not read: their shape does not matter, and they are written back as values.
  def test_other_events_are_not_checked
    write_file(home, ".claude/settings.json", '{"hooks": {"Notification": "x", "Stop": []}, "n": 1e2}')

    assert_equal [0, report(@settings), ""], install
    assert_equal({"hooks" => {"Notification" => "x", "Stop" => [GROUPS["Stop"]],
                              "SessionStart" => [GROUPS["SessionStart"]], "PreToolUse" => [GROUPS["PreToolUse"]]},
                  "n" => 100.0}, settings)
  end

  def test_a_symbolic_link_leads_to_the_file_that_wt_writes
    target = write_file(sandbox, "dotfiles/settings.json", '{"model": "x"}')
    FileUtils.mkdir_p(File.dirname(@settings))
    File.symlink("../../dotfiles/settings.json", @settings)

    assert_installed_twice(@settings, dir: sandbox)
    assert File.symlink?(@settings)
    assert_equal "../../dotfiles/settings.json", File.readlink(@settings)
    assert_equal({"model" => "x", "hooks" => ALL_ADDED}, settings(target))
    assert_equal ["settings.json"], Dir.children(File.dirname(target))
  end

  def test_a_symbolic_link_to_a_missing_file_is_refused
    FileUtils.mkdir_p(File.dirname(@settings))
    File.symlink(File.join(sandbox, "missing.json"), @settings)
    before = snapshot

    code, out, err = install

    assert_equal [20, "", "wt: #{@settings} is a symbolic link to a missing file\n"], [code, out, err]
    assert_equal before, snapshot
  end

  def test_a_file_or_a_folder_without_write_permission_is_refused
    skip "root writes without the permission" if Process.uid.zero?

    write_file(home, ".claude/settings.json", "{}")
    File.chmod(0o444, @settings)
    before = snapshot

    assert_equal [20, "", "wt: #{@settings} is not writable\n"], install
    assert_equal before, snapshot

    # With the hooks already there nothing is written: a read-only file is no reason to fail.
    File.chmod(0o644, @settings)
    assert_equal 0, install[0]
    File.chmod(0o444, @settings)
    before = snapshot
    code, out, = install

    assert_equal [0, "#{@settings} already runs the hooks of wt: nothing to write"], [code, out.lines.first.chomp]
    assert_equal before, snapshot

    File.chmod(0o644, @settings)
    File.write(@settings, "{}")
    File.chmod(0o555, File.dirname(@settings))
    before = snapshot
    code, out, err = install

    assert_equal [20, ""], [code, out]
    assert_operator err, :start_with?, "wt: cannot write #{@settings}: Permission denied"
    assert_equal before, snapshot

    File.chmod(0o755, File.dirname(@settings))
    File.chmod(0o000, @settings)
    code, out, err = install

    assert_equal [20, ""], [code, out]
    assert_operator err, :start_with?, "wt: cannot read #{@settings}: Permission denied"
  end

  def test_a_folder_in_place_of_the_file_is_refused
    FileUtils.mkdir_p(@settings)

    code, out, err = install

    assert_equal [20, ""], [code, out]
    assert_operator err, :start_with?, "wt: cannot read #{@settings}: Is a directory"
  end

  # The line goes to info/exclude before the settings: the settings stay as they are.
  def test_local_install_with_an_info_exclude_without_write_permission_is_refused
    skip "root writes without the permission" if Process.uid.zero?

    main = create_repo
    exclude = File.join(main, ".git", "info", "exclude")
    File.chmod(0o444, exclude)

    code, out, err = install("--local", dir: main)

    assert_equal [20, ""], [code, out]
    assert_operator err, :start_with?, "wt: cannot write #{exclude}: Permission denied"
    refute_path_exists File.join(main, ".claude")
  end

  def test_local_install_from_a_linked_worktree_writes_the_file_of_the_main_worktree
    main = create_repo
    linked = add_worktree(main, File.join(sandbox, "linked"), "--detach")
    local = File.join(main, ".claude", "settings.local.json")
    exclude = File.join(main, ".git", "info", "exclude")

    assert_equal [0, report(local, %w[added added added],
      "Added /.claude/settings.local.json to #{exclude}: git status does not show it"), ""], install("--local", dir: linked)
    assert_equal [0, present_report(local), ""], install("--local", dir: main)
    refute_path_exists File.join(linked, ".claude")
    assert_equal "", git(main, "status", "--porcelain", "--untracked-files=all")
  end

  def test_local_file_tracked_by_git_gets_no_line_in_info_exclude
    main = create_repo
    commit_file(main, ".claude/settings.local.json", "{}\n")
    local = File.join(main, ".claude", "settings.local.json")
    exclude = File.join(main, ".git", "info", "exclude")
    before = File.read(exclude)

    assert_equal [0, report(local, %w[added added added], "Git tracks #{local}: git status shows its changes"), ""],
      install("--local", dir: main)
    assert_equal before, File.read(exclude)
  end

  def test_local_file_ignored_by_git_gets_no_line_in_info_exclude
    main = create_repo
    commit_file(main, ".gitignore", "/.claude/\n")
    local = File.join(main, ".claude", "settings.local.json")
    exclude = File.join(main, ".git", "info", "exclude")
    before = File.read(exclude)

    assert_equal [0, report(local), ""], install("--local", dir: main)
    assert_equal before, File.read(exclude)
    assert_equal "", git(main, "status", "--porcelain", "--untracked-files=all")
  end

  # Without the hooks to add, the line still goes to info/exclude.
  def test_local_install_adds_the_missing_line_when_the_hooks_are_there
    main = create_repo
    local = write_file(main, ".claude/settings.local.json", JSON.generate("hooks" => ALL_ADDED))
    exclude = File.join(main, ".git", "info", "exclude")

    assert_equal [0, present_report(local, "Added /.claude/settings.local.json to #{exclude}: git status does not show it"), ""],
      install("--local", dir: main)
  end

  def test_local_install_outside_a_repository_is_refused
    before = snapshot

    code, out, err = install("--local")

    assert_equal [20, ""], [code, out]
    assert_operator err, :start_with?, "wt: not a Git repository: #{sandbox}"
    assert_equal before, snapshot
  end

  # Runner drops GIT_DIR: the repository is the one of the current directory.
  def test_local_install_with_an_inherited_git_dir_writes_the_repository_of_the_current_directory
    main = create_repo
    other = create_repo("other")

    code, out, err = install("--local", dir: main, env: {"GIT_DIR" => File.join(other, ".git")})

    assert_equal [0, ""], [code, err]
    assert_operator out, :start_with?, "Wrote #{main}/.claude/settings.local.json\n"
    refute_path_exists File.join(other, ".claude")
  end

  %i[non_ascii not_utf8 nested_worktree submodule removed_cwd].each do |name|
    define_method(:"test_local_install_in_the_#{name}_case") do
      hostile = hostile_case(name)
      local = File.join(hostile.main, ".claude", "settings.local.json")

      code, out, err = wt_in(hostile, "hooks", "install", "--local")

      refute_match BACKTRACE, err.b
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        refute_path_exists local
        refute_path_exists File.join(hostile.dir, ".claude")
      else
        assert_equal [0, ""], [code, err]
        assert_operator out.b, :start_with?, "Wrote #{local}\n".b
        assert_equal({"hooks" => ALL_ADDED}, settings(local))
        assert_equal "", git(hostile.main, "status", "--porcelain", "--untracked-files=all")
      end
    end
  end

  def test_global_install_with_a_home_that_is_not_ascii
    file = File.join(sandbox, "hömé ñ", ".claude", "settings.json")

    code, out, err = install(env: {"HOME" => File.join(sandbox, "hömé ñ")})

    assert_equal [0, report(file).b, ""], [code, out.b, err]
    assert_equal({"hooks" => ALL_ADDED}, settings(file))
  end
end
