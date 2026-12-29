# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# The commands that the tests start see only the environment that WtCommand declares.
class WtCommandTest < Minitest::Test
  include GitSandbox
  include WtCommand

  def test_a_variable_of_the_test_process_does_not_reach_the_command
    probe = ENV.fetch("WT_LEAK_PROBE", nil)
    ENV["WT_LEAK_PROBE"] = "1"
    code, out, err = run_clean("/usr/bin/env", "-0", dir: sandbox)
    env = parse_env(out)

    assert_equal [0, ""], [code, err]
    refute_includes env, "WT_LEAK_PROBE"
    expected = %w[GIT_AUTHOR_EMAIL GIT_AUTHOR_NAME GIT_CEILING_DIRECTORIES GIT_COMMITTER_EMAIL GIT_COMMITTER_NAME
      GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM HOME LC_ALL PATH]
    expected << "TMPDIR" if ENV.key?("TMPDIR")

    assert_equal expected, env.keys.sort
    assert_equal ["C", home, sandbox], env.values_at("LC_ALL", "HOME", "GIT_CEILING_DIRECTORIES")
    assert_path_exists home
    path = env["PATH"].split(File::PATH_SEPARATOR)

    assert_equal File.dirname(RbConfig.ruby), path.first unless Native::BINARY
    path.each { |dir| assert(%w[ruby git unison].any? { File.executable?(File.join(dir, it)) }, dir) }
  ensure
    ENV["WT_LEAK_PROBE"] = probe
  end

  def test_a_test_overrides_a_variable_and_removes_one_with_nil
    code, out, = run_clean("/usr/bin/env", "-0", dir: sandbox, env: {"PATH" => sandbox, "LC_ALL" => nil})
    env = parse_env(out)

    assert_equal 0, code
    assert_equal sandbox, env["PATH"]
    refute_includes env, "LC_ALL"
  end

  # Git reads $HOME/.config/git/ignore even with GIT_CONFIG_GLOBAL: the git of the test process uses
  # the HOME of the sandbox, so an ignore list of the user cannot change a test.
  def test_git_of_the_test_process_reads_the_home_of_the_sandbox
    write_file(home, ".config/git/ignore", "only-in-the-sandbox.md\n")
    repo = create_repo

    assert_equal [home, File.join(home, ".config")], ENV.values_at("HOME", "XDG_CONFIG_HOME")
    assert_equal "only-in-the-sandbox.md\n", git(repo, "check-ignore", "only-in-the-sandbox.md")
  end

  private

  # env, not Ruby: RubyGems adds PKG_CONFIG_PATH to the environment of the Ruby it starts.
  def parse_env(out) = out.split("\0").to_h { it.split("=", 2) }
end
