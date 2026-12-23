# frozen_string_literal: true

# The program of the merge helpers of a wt started with merge_pause.rb: it patches the helper, then
# runs exe/wt with the same arguments. The helper of
# the file WT_TEST_PAUSE_PATH stops at WT_TEST_PAUSE_AT: "start", before it opens the lock of its
# run, "merge", once it holds the shared flock of the run, before it reads the versions, or "end",
# after its last look at the replicas, before Unison publishes the merge. There it
# creates <WT_TEST_PAUSE_DIR>/paused and waits for <WT_TEST_PAUSE_DIR>/release: the test
# acts at a known point instead of catching a short window. Without a release in 60 seconds the
# helper exits with 1 and writes nothing. WT_TEST_PAUSE_PATH may hold more paths, one per line: the
# helper of the second one uses paused1 and release1, and so on.
#
# With WT_TEST_CHANGE_FILE every helper adds a line to that file at WT_TEST_CHANGE_AT, as an agent
# that never stops writing: also the second try of wt finds a change. With WT_TEST_CHANGE_LINES, a list of
# indexes, each helper changes the next of those lines instead.
require "wt"

module MergePause
  def self.wait(point, path)
    dir = ENV.fetch("WT_TEST_PAUSE_DIR", nil)
    index = ENV["WT_TEST_PAUSE_PATH"].to_s.b.split("\n").index(path.to_s.b)
    return unless dir && ENV["WT_TEST_PAUSE_AT"] == point && index

    suffix = index.zero? ? "" : index.to_s
    File.write(File.join(dir, "paused#{suffix}"), "")
    deadline = now + 60
    until File.exist?(File.join(dir, "release#{suffix}"))
      abort "merge pause: no release in 60 seconds" if now > deadline
      sleep 0.01
    end
  end

  def self.change(point)
    file = ENV.fetch("WT_TEST_CHANGE_FILE", nil)
    return unless file && ENV["WT_TEST_CHANGE_AT"] == point
    return File.write(file, "late\n", mode: "a") unless ENV.key?("WT_TEST_CHANGE_LINES")

    content = File.readlines(file)
    index = ENV["WT_TEST_CHANGE_LINES"].split(",").map(&:to_i).find { content[it] != "late\n" }
    content[index] = "late\n" if index
    File.write(file, content.join)
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

Wt::MergeHelper.prepend(Module.new do
  def run(args)
    MergePause.wait("start", args.first)
    super
  end

  private

  def merge(run_dir, replicas, path)
    MergePause.wait("merge", path)
    MergePause.change("merge")
    super.tap do
      MergePause.wait("end", path)
      MergePause.change("end")
    end
  end
end)

load File.expand_path("../../exe/wt", __dir__)
