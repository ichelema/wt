# frozen_string_literal: true

# Loaded with `ruby -r` into the exe/wt processes of the integration tests when COVERAGE is set
# (WtCommand#wt_command). It uses the stdlib Coverage, not SimpleCov: the tests also run wt in a
# directory that no longer exists, where `require "simplecov"` fails on getcwd, and they read its
# stdout, stderr and exit status, which this file leaves alone. At exit it writes the coverage of
# lib/ to coverage/children/, which coverage.rb adds to the one of the test process.
require "coverage"
require "fileutils"

Coverage.start(lines: true, branches: true)

root = File.expand_path("../..", __dir__)
at_exit do
  lib = File.join(root, "lib/")
  result = Coverage.result.select { |path, _| path.start_with?(lib) }
  dir = File.join(root, "coverage", "children")
  FileUtils.mkdir_p(dir)
  # A test may have lowered the size that a file can reach.
  Process.setrlimit(:FSIZE, Process.getrlimit(:FSIZE).last)
  File.binwrite(File.join(dir, "#{Process.pid}-#{rand(1 << 30)}.bin"), Marshal.dump(result))
end
