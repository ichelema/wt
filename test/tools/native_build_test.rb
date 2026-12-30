# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "tmpdir"

# test/support/native_build.sh with a Spinel that prints a version and compiles nothing (ICH-845): it stops when that
# is not the Spinel of wt, and when one of the two binaries does not compile, also in parallel.
class NativeBuildTest < Minitest::Test
  SCRIPT = File.expand_path("../support/native_build.sh", __dir__)
  COMMIT = File.read(SCRIPT)[/^SPINEL_COMMIT=(\h{40})$/, 1]
  VERSION = "spinel 2026.12.22+7665 (#{COMMIT[0, 9]}) [gcc 13.3.0 (cc)]".freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-native-build"))
    @source = File.join(@dir, "spinel")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_another_commit_of_spinel_is_refused
    ["spinel 2026.12.22+7408 (80763cbde) [gcc 16.2.1 (cc)]", "spinel unknown", "spinel (#{COMMIT[0, 6]})"].each do |version|
      spinel(version)

      assert_equal [1, "FAIL: wt is compiled with Spinel #{COMMIT}, not with #{version}\n"], build("--spinel", @source)
    end
  end

  # The commit is the right one, in any length: the script goes on, to the licenses.
  def test_the_commit_of_wt_is_accepted
    [9, 12, 40].each do |length|
      spinel("spinel 2026.12.22+7665 (#{COMMIT[0, length]}) [gcc 13.3.0 (cc)]")

      assert_equal [1, "FAIL: #{@source} has no licenses\n"], build("--spinel", @source)
    end
  end

  # A download or a compilation of Spinel that stopped halfway.
  def test_a_folder_without_a_compiled_spinel_is_refused
    Dir.mkdir(@source)

    assert_equal [1, "FAIL: #{@source} is not the source of Spinel, compiled\n"], build("--spinel", @source)
  end

  def test_a_binary_that_does_not_compile_stops_the_script
    [[], ["--parallel"]].product(%w[wt wt-points]).each do |parallel, broken|
      spinel(VERSION, "case \"$*\" in *\"/#{broken}\") echo broken; exit 1 ;; esac; touch \"$5\"")
      FileUtils.mkdir_p(File.join(@source, "packages/optparse"))
      FileUtils.touch(File.join(@source, "packages/optparse/BSDL"))
      status, err = build("--spinel", @source, *parallel)

      assert_equal 1, status
      assert_match(%r{\AFAIL: #{broken}: see .*/#{broken}\.log\n\z}, err)
    end
  end

  def test_wrong_options_print_the_usage
    [["--spinel"], ["--parallel"], ["--bogus", "x"], ["--spinel", @source, "--bogus"]].each do |arguments|
      _, err, status = Open3.capture3(SCRIPT, *arguments)

      assert_equal [2, "Usage: "], [status.exitstatus, err[0, 7]], arguments.inspect
    end
  end

  private

  # A Spinel that prints +version+, or runs the shell code +compile+.
  def spinel(version, compile = "exit 3")
    FileUtils.mkdir_p(File.join(@source, "bin"))
    File.write(File.join(@source, "bin/spinel"), "#!/bin/sh\n[ \"$1\" = --version ] && echo '#{version}' && exit\n#{compile}\n", perm: 0o755)
  end

  def build(*options)
    out = File.join(@dir, "out")
    FileUtils.rm_rf(out)
    _, err, status = Open3.capture3(SCRIPT, *options, out)
    [status.exitstatus, err]
  end
end
