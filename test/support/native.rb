# frozen_string_literal: true

require "minitest"

# With WT_NATIVE=<file> the integration tests start that binary, exe/wt compiled by Spinel, in place of the
# Ruby of this checkout. Only the tests that prove the binary pass: the others are skipped, because a
# test that calls lib/ in its own process, or loads Ruby code into wt, would prove the gem.
module Native
  ROOT = File.expand_path("../..", __dir__)
  BINARY = ENV["WT_NATIVE"]&.then { File.expand_path(it) }

  # Why +binary+ cannot run the tests, or nil: a binary older than the code would prove the code of before.
  def self.problem(binary)
    return "#{binary} is not an executable file" unless File.file?(binary) && File.executable?(binary)

    newer = Dir.glob(["lib/**/*.rb", "exe/wt"], base: ROOT).select { File.mtime(File.join(ROOT, it)) > File.mtime(binary) }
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

if Native::BINARY
  problem = Native.problem(Native::BINARY)
  abort "WT_NATIVE: #{problem}" if problem
end
Minitest::Test.include(Native)
