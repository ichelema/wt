# frozen_string_literal: true

require "minitest"

# With WT_NATIVE=<file> the integration tests start that binary, exe/wt compiled by Spinel, in place of the
# Ruby of this checkout. Only the tests that prove the binary pass: the others are skipped, because a
# test that calls lib/ in its own process would prove the gem.
#
# WT_NATIVE is the binary that is distributed. A test that stops wt at a point of wt_points.rb starts another
# one, WT_NATIVE_POINTS, which has the points inside; without it the test is skipped. native_build.sh makes both.
module Native
  ROOT = File.expand_path("../..", __dir__)
  BINARY = ENV["WT_NATIVE"]&.then { File.expand_path(it) }
  POINTS_BINARY = ENV["WT_NATIVE_POINTS"]&.then { File.expand_path(it) }
  # The file of the points, and a name that a binary holds only when it was compiled with them.
  POINTS = "test/support/wt_points.rb"
  MARK = "WT_TEST_POINTS"

  # Why +binary+ cannot run the tests, or nil: a binary older than the code would prove the code of before,
  # and the points must be in the binary of the tests and in no other.
  def self.problem(binary, points: false)
    return "#{binary} is not an executable file" unless File.file?(binary) && File.executable?(binary)
    return "#{binary} #{points ? "has no" : "has the"} points of #{POINTS}" unless File.binread(binary).include?(MARK) == points

    code = Dir.glob(["lib/**/*.rb", "exe/wt", *(POINTS if points)], base: ROOT)
    newer = code.select { File.mtime(File.join(ROOT, it)) > File.mtime(binary) }
    "#{binary} is older than #{newer.min}: compile it again" if newer.any?
  end

  # Skips a test that needs the Ruby of this checkout.
  def needs_ruby(reason) = (skip "not for a binary: #{reason}" if BINARY)

  # The test starts the binary: see after_teardown.
  def native_started = @native_started = true

  # A test that ends without a start of the binary proved nothing about it.
  def after_teardown
    super
    skip "not for a binary: the test did not start wt" if BINARY && !@native_started && failures.empty?
  end
end

abort "WT_NATIVE_POINTS needs WT_NATIVE" if Native::POINTS_BINARY && !Native::BINARY
{"WT_NATIVE" => Native::BINARY, "WT_NATIVE_POINTS" => Native::POINTS_BINARY}.each do |name, binary|
  problem = Native.problem(binary, points: name == "WT_NATIVE_POINTS") if binary
  abort "#{name}: #{problem}" if problem
end
Minitest::Test.include(Native)
