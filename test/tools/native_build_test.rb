# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# test/support/native_build.sh stops before it compiles anything when the Spinel that it gets is not the one that
# compiles wt (ICH-845). A Spinel that only prints a version is enough.
class NativeBuildTest < Minitest::Test
  SCRIPT = File.expand_path("../support/native_build.sh", __dir__)
  COMMIT = File.read(SCRIPT)[/^SPINEL_COMMIT=(\h{40})$/, 1]

  def test_another_commit_of_spinel_is_refused
    ["spinel 2026.12.22+7408 (80763cbde) [gcc 16.2.1 (cc)]", "spinel unknown", "spinel (#{COMMIT[0, 6]})"].each do |version|
      status, err = build(version)

      assert_equal 1, status, version
      assert_equal "FAIL: wt is compiled with Spinel #{COMMIT}, not with #{version}\n", err
    end
  end

  # The commit is the right one, in any length: the script goes on, to the source that the archive needs.
  def test_the_commit_of_wt_is_accepted
    [9, 12, 40].each do |length|
      status, err = build("spinel 2026.12.22+7665 (#{COMMIT[0, length]}) [gcc 13.3.0 (cc)]")

      assert_equal 1, status
      assert_match(/\AFAIL: .*spinel is not in the source of Spinel\n\z/, err)
    end
  end

  private

  def build(version)
    Dir.mktmpdir("wt-native-build") do |dir|
      spinel = File.join(dir, "spinel")
      File.write(spinel, "#!/bin/sh\necho '#{version}'\n", perm: 0o755)
      _, err, status = Open3.capture3(SCRIPT, "--spinel", spinel, File.join(dir, "out"))
      [status.exitstatus, err]
    end
  end
end
