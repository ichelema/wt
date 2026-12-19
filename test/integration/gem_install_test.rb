# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

class GemInstallTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def test_built_gem_installs_a_working_wt_command
    Dir.mktmpdir("wt-gem-install") do |tmp|
      gem_file = File.join(tmp, "wt-sync.gem")
      gem_home = File.join(tmp, "gem_home")
      bin_dir = File.join(tmp, "bin")
      # RubyGems signs the gem with ~/.gem/gem-private_key.pem when the user has one, and asks for
      # its pass phrase: the build must not depend on the HOME of the user.
      home = {"HOME" => File.join(tmp, "home")}
      Dir.mkdir(home["HOME"])

      run!(home, "gem", "build", "wt-sync.gemspec", "--output", gem_file, chdir: ROOT)
      run!(home, "gem", "install", "--local", "--no-document",
        "--install-dir", gem_home, "--bindir", bin_dir, gem_file, chdir: tmp)

      # Without Bundler's variables and with GEM_HOME pointing at the temporary
      # repository, the command can only load the installed copy of the gem.
      env = {"GEM_HOME" => gem_home, "GEM_PATH" => gem_home}
      stdout, stderr, status = unbundled { Open3.capture3(env, File.join(bin_dir, "wt"), "version", chdir: tmp) }

      assert_equal "", stderr
      assert_equal "wt #{Wt::VERSION}\n", stdout
      assert_equal 0, status.exitstatus

      stdout, stderr, status = unbundled { Open3.capture3(env, File.join(bin_dir, "wt"), "bogus", chdir: tmp) }

      assert_equal "", stdout
      assert_includes stderr, "wt: unknown command 'bogus'"
      assert_equal 64, status.exitstatus
    end
  end

  private

  def run!(env, *command, chdir:)
    output, status = unbundled { Open3.capture2e(env, *command, chdir: chdir) }
    assert status.success?, "#{command.join(" ")} failed:\n#{output}"
  end

  def unbundled(&block)
    defined?(Bundler) ? Bundler.with_unbundled_env(&block) : yield
  end
end
