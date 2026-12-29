# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

class DoctorTest < Minitest::Test
  include GitSandbox
  include WtCommand

  MISSING_HOOKS = "missing SessionStart, PreToolUse, Stop: run 'wt hooks install'"
  NO_WT = "wt is not in the PATH: the hooks of Claude Code cannot run it; install it with " \
          "'gem install wt-sync'"

  def setup
    @main = create_repo
    @git_dir = File.join(@main, ".git")
    @state = File.join(@git_dir, "unison")
    @config = File.join(@state, "config.yml")
    @exclude = File.join(@git_dir, "info", "exclude")
    @hook = File.join(@git_dir, "hooks", "post-checkout")
    @git_version = git(@main, "--version")[/\d+(\.\d+)+/]
    @settings = File.join(home, ".claude", "settings.json")
    @local = File.join(@main, ".claude", "settings.local.json")
    # A fake unison keeps the version check independent of the installed Unison.
    @env = {"PATH" => path_with(unison: Wt::Dependencies::TESTED_UNISON)}
  end

  # The Ruby that wt runs on: a binary prints the version that Spinel declares.
  def ruby_version
    return RUBY_VERSION unless Native::BINARY

    wt("doctor", "--json", dir: sandbox)[1][/"ruby","status":"ok","message":"(\d+\.\d+\.\d+)"/, 1] || flunk("no version of Ruby")
  end

  def test_all_checks_pass_after_init_from_the_main_and_a_linked_worktree
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    wt("init", dir: @main, env: @env)
    wt("hooks", "install", dir: @main)
    env = {"PATH" => path_with(unison: Wt::Dependencies::TESTED_UNISON, wt: true)}

    [@main, linked].each do |dir|
      assert_equal [0, <<~TEXT, ""], wt("doctor", dir:, env:)
        ok       ruby: #{ruby_version}
        ok       git: #{@git_version}
        ok       unison: 2.54.0
        ok       repository: main worktree #{@main}, Git directory #{@git_dir}
        ok       state: #{@state}
        ok       config: shared paths: CLAUDE.md, handoff.md, memory
        ok       exclude: #{@exclude}
        ok       hook: #{@hook}
        ok       claude hooks: SessionStart, PreToolUse, Stop in #{@settings}
        ok       wt: #{env["PATH"]}/wt, version #{Wt::VERSION}
      TEXT
    end
  end

  def test_json_output_lists_the_checks_and_their_outcome
    wt("init", dir: @main, env: @env)

    code, out, err = wt("doctor", "--json", dir: @main, env: @env)

    assert_equal [0, ""], [code, err]
    assert_equal({"ok" => true, "checks" => [
      {"name" => "ruby", "status" => "ok", "message" => ruby_version},
      {"name" => "git", "status" => "ok", "message" => @git_version},
      {"name" => "unison", "status" => "ok", "message" => "2.54.0"},
      {"name" => "repository", "status" => "ok",
       "message" => "main worktree #{@main}, Git directory #{@git_dir}"},
      {"name" => "state", "status" => "ok", "message" => @state},
      {"name" => "config", "status" => "ok", "message" => "shared paths: CLAUDE.md, handoff.md, memory"},
      {"name" => "exclude", "status" => "ok", "message" => @exclude},
      {"name" => "hook", "status" => "ok", "message" => @hook},
      {"name" => "claude hooks", "status" => "warning", "message" => MISSING_HOOKS},
      {"name" => "wt", "status" => "warning", "message" => NO_WT}
    ]}, JSON.parse(out))

    File.write(@exclude, "")
    code, out, err = wt("doctor", "--json", dir: @main, env: @env)
    report = JSON.parse(out)

    assert_equal [20, ""], [code, err]
    refute report["ok"]
    assert_equal({"name" => "exclude", "status" => "failed",
                   "message" => "#{@exclude} has no /CLAUDE.md, /handoff.md, /memory: run 'wt init'"},
      report["checks"].find { it["name"] == "exclude" })
  end

  # Linux file names are bytes: a JSON document cannot carry the ones that are not UTF-8.
  def test_json_output_is_valid_when_a_path_has_bytes_that_are_not_utf8
    main = create_repo("caf\xE9 repo")
    wt("init", dir: main, env: @env)

    code, out, err = wt("doctor", "--json", dir: main, env: @env)

    assert_equal [0, ""], [code, err]
    assert_predicate out, :valid_encoding?
    assert_equal "main worktree #{sandbox}/caf� repo, Git directory #{sandbox}/caf� repo/.git",
      JSON.parse(out)["checks"].find { it["name"] == "repository" }["message"]
    # The text output keeps the bytes of the name as they are.
    assert_includes wt("doctor", dir: main, env: @env)[1].b, "main worktree #{sandbox}/caf\xE9 repo,".b
  end

  # File.realpath labels a name that is not valid UTF-8 as binary text, and Ruby refuses to join or
  # compare binary text with a UTF-8 name that is not ASCII.
  def test_name_that_is_not_utf8_next_to_a_non_ascii_name_is_not_a_crash
    not_utf8_main = create_repo("caf\xE9 repo")
    non_ascii_main = create_repo("repo ünï")
    add_worktree(non_ascii_main, File.join(sandbox, "b\xFCro"), "--detach")
    add_worktree(@main, File.join(@main, "wts/b\xFCro"), "--detach")

    [not_utf8_main, non_ascii_main, @main].each do |main|
      config = File.join(main, ".git", "unison", "config.yml")

      assert_equal [0, ""], wt("init", dir: main, env: @env).values_at(0, 2)
      File.write(config, "version: 1\npaths:\n  - nötes.md\n")

      assert_equal [0, ""], wt("init", dir: main, env: @env).values_at(0, 2)
      assert_equal [0, ""], wt("doctor", dir: main, env: @env).values_at(0, 2)
      code, out, err = wt("doctor", "--json", dir: main, env: @env)

      assert_equal [0, ""], [code, err]
      assert JSON.parse(out)["ok"]
    end

    File.write(File.join(@main, ".git", "unison", "config.yml"), "version: 1\npaths:\n  - nötes.md\n  - wts\n")
    code, out, err = wt("init", dir: @main, env: @env)

    assert_equal [20, ""], [code, out]
    assert_equal "wt: invalid paths in the allowlist:\n  wts: contains the worktree wts/b\xFCro\n".b, err.b
  end

  def test_repository_without_init_fails_and_names_the_command
    code, out, err = wt("doctor", dir: @main, env: @env)

    assert_equal [20, ""], [code, err]
    assert_includes out, "failed   state: #{@state} does not exist: run 'wt init'\n"
    assert_equal ["ruby", "git", "unison", "repository", "state", "claude hooks", "wt"], check_names(out)
    refute_path_exists @state
  end

  def test_incomplete_state_fails
    wt("init", dir: @main, env: @env)
    Dir.rmdir(File.join(@state, "pairs"))
    Dir.rmdir(File.join(@state, "state"))

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 20, code
    assert_includes out, "failed   state: #{@state} has no pairs, state: run 'wt init'\n"
    assert_includes out, "ok       config: "
  end

  def test_invalid_configuration_fails
    wt("init", dir: @main, env: @env)

    {"version: 1\npaths: [memory]\ncolour: red\n" => "#{@config}: unknown key \"colour\"",
     "version: 1\npaths: [memory\n" => "#{@config}: invalid configuration: ",
     "version: 1\npaths: [.git, ../up]\n" =>
        "invalid shared paths: .git: has a '.git' segment; ../up: has a '..' segment"}.each do |yaml, message|
      File.write(@config, yaml)
      code, out, = wt("doctor", dir: @main, env: @env)

      assert_equal 20, code, yaml
      assert_includes out, "failed   config: #{message}"
      # The hook does not depend on the configuration: its check still runs.
      assert_equal ["ruby", "git", "unison", "repository", "state", "config", "hook", "claude hooks", "wt"], check_names(out), yaml
      assert_includes out, "ok       hook: #{@hook}\n", yaml
    end
  end

  def test_shared_path_tracked_by_git_fails
    wt("init", dir: @main, env: @env)
    write_file(@main, "memory/notes.md")
    git(@main, "add", "--force", "memory/notes.md")

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 20, code
    assert_includes out, "failed   config: invalid shared paths: memory: contains files tracked by Git\n"
  end

  def test_missing_line_in_info_exclude_fails
    wt("init", dir: @main, env: @env)
    File.write(@exclude, File.read(@exclude).sub("/memory\n", ""))

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 20, code
    assert_includes out, "failed   exclude: #{@exclude} has no /memory: run 'wt init'\n"
  end

  # A duplicate in the block is a line that wt init removes, also when Git keeps the path hidden.
  def test_a_duplicate_in_the_block_is_a_line_that_wt_init_removes
    wt("init", dir: @main, env: @env)
    File.write(@exclude, File.read(@exclude).sub("/memory\n", "/memory\n/memory\n"))

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 20, code
    assert_includes out, "failed   exclude: #{@exclude} has lines that wt init removes: /memory: run 'wt init'\n"
  end

  # wt init does not repair the markers: the message does not name it.
  def test_markers_of_the_block_that_wt_cannot_read_fail_without_naming_wt_init
    wt("init", dir: @main, env: @env)
    File.write(@exclude, File.read(@exclude).sub("# END wt-sync\n", ""))

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 20, code
    assert_includes out, "failed   exclude: #{@exclude}: the lines of wt are not between one '# BEGIN wt-sync: " \
                         "lines rewritten by wt init' line and one '# END wt-sync' line: fix the file by hand\n"
  end

  # A line of the block that is not UTF-8, in a repository whose path is not ASCII, without a UTF-8
  # locale: the text output keeps its bytes, the JSON output is valid.
  def test_a_line_of_the_block_that_is_not_utf8_is_reported_in_text_and_json
    main = create_repo("repo ünï")
    exclude = File.join(main, ".git", "info", "exclude")
    wt("init", dir: main, env: @env)
    File.binwrite(exclude, File.binread(exclude).sub("/memory\n", "/memory\n/old\xFF\n".b))

    code, out, err = wt("doctor", dir: main, env: @env.merge("LC_ALL" => "C"))

    assert_equal [20, ""], [code, err]
    assert_includes out.b, "failed   exclude: #{exclude} has lines that wt init removes: /old\xFF: run 'wt init'\n".b

    code, out, = wt("doctor", "--json", dir: main, env: @env.merge("LC_ALL" => "C"))

    assert_equal 20, code
    assert_equal "#{exclude} has lines that wt init removes: /old\uFFFD: run 'wt init'",
      JSON.parse(out)["checks"].find { it["name"] == "exclude" }["message"]
  end

  def test_missing_unison_fails_and_the_other_checks_still_run
    wt("init", dir: @main, env: @env)

    code, out, err = wt("doctor", dir: @main, env: {"PATH" => path_with})

    assert_equal [20, ""], [code, err]
    assert_includes out, "failed   unison: unison: command not found\n"
    assert_includes out, "ok       exclude: #{@exclude}\n"
  end

  def test_missing_git_fails_and_skips_the_checks_that_need_it
    empty = Dir.mktmpdir("empty", sandbox)

    code, out, err = wt("doctor", dir: @main, env: {"PATH" => empty})

    assert_equal [20, ""], [code, err]
    # Without a repository the hooks of Claude Code are looked for in the global file.
    assert_equal ["ok       ruby: #{ruby_version}\n", "failed   git: git: command not found\n",
      "failed   unison: unison: command not found\n", "warning  claude hooks: #{MISSING_HOOKS}\n",
      "warning  wt: #{NO_WT}\n"], out.lines
  end

  def test_untested_unison_version_is_a_warning_and_exits_with_0
    wt("init", dir: @main, env: @env)

    code, out, err = wt("doctor", dir: @main, env: {"PATH" => path_with(unison: "2.99.1")})

    assert_equal [0, ""], [code, err]
    assert_includes out, "warning  unison: 2.99.1 (wt is tested with Unison 2.54.0)\n"

    report = JSON.parse(wt("doctor", "--json", dir: @main, env: {"PATH" => path_with(unison: "2.99.1")})[1])

    assert report["ok"]
    assert_equal "warning", report["checks"][2]["status"]
  end

  def test_bare_repository_and_directory_outside_a_repository_fail
    bare = File.join(sandbox, "bare.git")
    git(sandbox, "init", "-q", "--bare", bare)

    {bare => "bare Git repositories are not supported: #{bare}",
     sandbox => "not a Git repository: #{sandbox}"}.each do |dir, message|
      code, out, = wt("doctor", dir:, env: @env)

      assert_equal 20, code
      assert_operator out.lines[3], :start_with?, "failed   repository: #{message}"
      assert_equal ["ruby", "git", "unison", "repository", "claude hooks", "wt"], check_names(out)
    end
  end

  def test_doctor_changes_no_file_with_and_without_the_state
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    write_file(@main, "CLAUDE.md", "context")

    2.times do
      [@main, linked].each do |dir|
        before = snapshot
        wt("doctor", dir:, env: @env)
        wt("doctor", "--json", dir:, env: @env)

        assert_equal before, snapshot
      end
      wt("init", dir: @main, env: @env)
    end
  end

  # The real Unison: its version is read, and nothing is written in the home directory.
  def test_real_unison_version_is_read_without_touching_the_home_directory
    code, out, = wt("doctor", "--json", dir: @main)
    unison = JSON.parse(out)["checks"].find { it["name"] == "unison" }

    assert_equal 20, code, "the state is missing, so the command fails"
    assert_includes %w[ok warning], unison["status"]
    assert_match(/\A\d+\.\d+/, unison["message"])
    assert_empty Dir.children(home)
  end

  def test_hooks_of_claude_code_missing_are_a_warning_and_exit_with_0
    wt("init", dir: @main, env: @env)

    code, out, err = wt("doctor", dir: @main, env: @env)

    assert_equal [0, ""], [code, err]
    assert_includes out, "warning  claude hooks: #{MISSING_HOOKS}\n"

    # One hook missing in both files.
    write_file(home, ".claude/settings.json", JSON.generate("hooks" => {"Stop" => [{"hooks" => [{"type" => "command", "command" => "wt hook stop"}]}]}))

    assert_includes wt("doctor", dir: @main, env: @env)[1], "warning  claude hooks: missing SessionStart, PreToolUse: run 'wt hooks install'\n"
  end

  def test_hooks_of_claude_code_in_the_global_file_are_ok_also_outside_a_repository
    wt("hooks", "install", dir: sandbox)

    [@main, sandbox].each do |dir|
      assert_includes wt("doctor", dir:, env: @env)[1], "ok       claude hooks: SessionStart, PreToolUse, Stop in #{@settings}\n"
    end
  end

  # Known limit (WT_PLAN.md, section 9): a session started in a linked worktree may not read the local file.
  def test_hooks_of_claude_code_only_in_the_local_file_are_ok_with_a_note
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    wt("hooks", "install", "--local", dir: @main)

    [@main, linked].each do |dir|
      assert_includes wt("doctor", dir:, env: @env)[1], "ok       claude hooks: SessionStart, PreToolUse, Stop in #{@local}; " \
                                                         "a session started in a linked worktree may not read #{@local}\n"
    end

    write_file(home, ".claude/settings.json",
      JSON.generate("hooks" => {"SessionStart" => [{"hooks" => [{"type" => "command", "command" => "wt hook session-start"}]}]}))

    assert_includes wt("doctor", dir: @main, env: @env)[1], "ok       claude hooks: SessionStart in #{@settings} and #{@local}; " \
                                                            "PreToolUse, Stop in #{@local}; a session started in a linked worktree may not read #{@local}\n"
  end

  def test_settings_that_wt_cannot_read_are_a_warning
    wt("init", dir: @main, env: @env)
    wt("hooks", "install", "--local", dir: @main)
    write_file(home, ".claude/settings.json", "[]")

    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 0, code
    assert_includes out, "warning  claude hooks: #{@settings}: the settings are not a JSON object\n"

    File.write(@local, "{")
    code, out, = wt("doctor", dir: @main, env: @env)

    assert_equal 0, code
    assert_match(/^warning  claude hooks: #{Regexp.escape(@settings)}: the settings are not a JSON object; #{Regexp.escape(@local)} is not valid JSON: .*; #{Regexp.escape(MISSING_HOOKS)}\n/, out)

    code, out, = wt("doctor", dir: @main, env: @env.merge("HOME" => "home"))

    assert_equal 0, code
    assert_includes out, "warning  claude hooks: HOME is not an absolute path: home; #{@local} is not valid JSON: "
  end

  def test_doctor_reads_the_settings_of_claude_code_without_writing
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    wt("init", dir: @main, env: @env)
    wt("hooks", "install", dir: @main)
    wt("hooks", "install", "--local", dir: @main)
    File.write(@settings, File.read(@settings).sub("wt hook stop", "wt hook stop || true"))
    before = snapshot

    [@main, linked].each do |dir|
      wt("doctor", dir:, env: @env)
      wt("doctor", "--json", dir:, env: @env)
    end

    assert_equal before, snapshot
  end

  def test_wt_in_the_path_is_run_with_version_json
    {"exec #{Shellwords.join(wt_command)} \"$@\"" => ["ok", ", version #{Wt::VERSION}"],
     "echo 'wt: unknown command' >&2; exit 2" => ["warning", " is not wt #{Wt::VERSION}: 'version --json' exited with 2, " \
                                                             "and the hooks of Claude Code run it"],
     "echo '{\"version\": \"0.0.0\"}'" => ["warning", " is not wt #{Wt::VERSION}: 'version --json' printed something else, " \
                                                     "and the hooks of Claude Code run it"],
     "echo 'worktrunk 1.0'" => ["warning", " is not wt #{Wt::VERSION}: 'version --json' printed something else, " \
                                          "and the hooks of Claude Code run it"]}.each do |body, (status, message)|
      env = {"PATH" => path_with(unison: Wt::Dependencies::TESTED_UNISON, wt: body)}

      code, out, err = wt("doctor", dir: @main, env:)

      assert_equal [20, ""], [code, err], "the state is missing, so the command fails"
      assert_equal "#{status.ljust(8)} wt: #{env["PATH"]}/wt#{message}\n", out.lines.last, body
    end
  end

  # An empty entry of the PATH is the current directory, for the shell and for the hooks that it runs
  # (finding #4 of the review of PR #13): the first, a middle and the last entry.
  def test_an_empty_entry_of_the_path_is_the_current_directory
    dir = path_with(unison: Wt::Dependencies::TESTED_UNISON)
    File.write(File.join(@main, "wt"), "#!/bin/sh\nexec #{Shellwords.join(wt_command)} \"$@\"\n", perm: 0o755)

    [":#{dir}", "#{dir}::/nonexistent", "#{dir}:"].each do |path|
      code, out, = wt("doctor", dir: @main, env: {"PATH" => path})

      assert_equal 20, code, "the state is missing, so the command fails"
      assert_equal "#{"ok".ljust(8)} wt: ./wt, version #{Wt::VERSION}\n", out.lines.last, path
    end
  end

  def test_wt_in_the_path_that_cannot_start_is_a_warning
    env = {"PATH" => path_with(unison: Wt::Dependencies::TESTED_UNISON)}
    File.write(File.join(env["PATH"], "wt"), "#!/nonexistent/interpreter\n", perm: 0o755)

    code, out, = wt("doctor", dir: @main, env:)

    assert_equal 20, code
    assert_equal "warning  wt: #{env["PATH"]}/wt is not wt #{Wt::VERSION}: #{env["PATH"]}/wt: command not found\n", out.lines.last
  end

  private

  def check_names(out)
    out.lines.map { it[/\A\S+ +([^:]+):/, 1] }
  end

  # A PATH with git and, when a version is given, a fake unison that prints it. +wt+ adds a wt that
  # runs exe/wt of this checkout (true) or the given shell code.
  def path_with(unison: nil, wt: nil)
    dir = path_with_only(Dir.mktmpdir("bin", sandbox), "git")
    if unison
      File.write(File.join(dir, "unison"), "#!/bin/sh\necho 'unison version #{unison} (ocaml 5.4.1)'\n", perm: 0o755)
    end
    wt = "exec #{Shellwords.join(wt_command)} \"$@\"" if wt == true
    File.write(File.join(dir, "wt"), "#!/bin/sh\n#{wt}\n", perm: 0o755) if wt
    dir
  end
end
