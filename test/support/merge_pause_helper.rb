# frozen_string_literal: true

# The program of the merge helpers of a wt started with merge_pause.rb: it patches the helper, then
# runs exe/wt with the same arguments. The helper of
# the file WT_TEST_PAUSE_PATH stops at WT_TEST_PAUSE_AT: "start", before it opens the lock of its
# run, or "merge", once it holds the shared flock of the run, before it reads the versions. There it
# creates <WT_TEST_PAUSE_DIR>/paused and waits for <WT_TEST_PAUSE_DIR>/release: the test
# acts at a known point instead of catching a short window. Without a release in 60 seconds the
# helper exits with 1 and writes nothing.
require "wt"

module MergePause
  def self.wait(point, path)
    dir = ENV.fetch("WT_TEST_PAUSE_DIR", nil)
    return unless dir && ENV["WT_TEST_PAUSE_AT"] == point && ENV["WT_TEST_PAUSE_PATH"].to_s.b == path.to_s.b

    File.write(File.join(dir, "paused"), "")
    deadline = now + 60
    until File.exist?(File.join(dir, "release"))
      abort "merge pause: no release in 60 seconds" if now > deadline
      sleep 0.01
    end
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

Wt::MergeHelper.prepend(Module.new do
  def run(args)
    MergePause.wait("start", args.first)
    super
  end

  private

  def merge(run_dir, hub, path)
    MergePause.wait("merge", path)
    super
  end
end)

load File.expand_path("../../exe/wt", __dir__)
