# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

class DoctorTest < Minitest::Test
  include GitSandbox
  include WtCommand

  def setup
    @main = create_repo
    @git_dir = File.join(@main, ".git")
    @state = File.join(@git_dir, "unison")
    @config = File.join(@state, "config.yml")
    @exclude = File.join(@git_dir, "info", "exclude")
    @hook = File.join(@git_dir, "hooks", "post-checkout")
    @git_version = git(@main, "--version")[/\d+(\.\d+)+/]
    # A fake unison keeps the version check independent of the installed Unison.
    @env = {"PATH" => path_with(unison: Wt::Dependencies::TESTED_UNISON)}
  end

  def test_all_checks_pass_after_init_from_the_main_and_a_linked_worktree
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    wt("init", dir: @main, env: @env)

    [@main, linked].each do |dir|
      assert_equal [0, <<~TEXT, ""], wt("doctor", dir:, env: @env)
        ok       ruby: #{RUBY_VERSION}
        ok       git: #{@git_version}
        ok       unison: 2.54.0
        ok       repository: main worktree #{@main}, Git directory #{@git_dir}
        ok       state: #{@state}
        ok       config: shared paths: CLAUDE.md, handoff.md, memory
        ok       exclude: #{@exclude}
        ok       hook: #{@hook}
      TEXT
    end
  end

  def test_json_output_lists_the_checks_and_their_outcome
    wt("init", dir: @main, env: @env)

    code, out, err = wt("doctor", "--json", dir: @main, env: @env)

    assert_equal [0, ""], [code, err]
    assert_equal({"ok" => true, "checks" => [
      {"name" => "ruby", "status" => "ok", "message" => RUBY_VERSION},
      {"name" => "git", "status" => "ok", "message" => @git_version},
      {"name" => "unison", "status" => "ok", "message" => "2.54.0"},
      {"name" => "repository", "status" => "ok",
       "message" => "main worktree #{@main}, Git directory #{@git_dir}"},
      {"name" => "state", "status" => "ok", "message" => @state},
      {"name" => "config", "status" => "ok", "message" => "shared paths: CLAUDE.md, handoff.md, memory"},
      {"name" => "exclude", "status" => "ok", "message" => @exclude},
      {"name" => "hook", "status" => "ok", "message" => @hook}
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
    assert_equal "failed   state: #{@state} does not exist: run 'wt init'\n", out.lines.last
    assert_equal %w[ruby git unison repository state], check_names(out)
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
      assert_equal %w[ruby git unison repository state config hook], check_names(out), yaml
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
    assert_equal ["ok       ruby: #{RUBY_VERSION}\n", "failed   git: git: command not found\n",
      "failed   unison: unison: command not found\n"], out.lines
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
      assert_operator out.lines.last, :start_with?, "failed   repository: #{message}"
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

  private

  def check_names(out)
    out.lines.map { it.split[1].delete_suffix(":") }
  end

  # A PATH with git and, when a version is given, a fake unison that prints it.
  def path_with(unison: nil)
    dir = path_with_only(Dir.mktmpdir("bin", sandbox), "git")
    if unison
      File.write(File.join(dir, "unison"), "#!/bin/sh\necho 'unison version #{unison} (ocaml 5.4.1)'\n", perm: 0o755)
    end
    dir
  end
end
