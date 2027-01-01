# frozen_string_literal: true

# The points where a test stops a running wt, or changes something under it (ICH-844). Neither the gem nor
# the binary that is distributed contains them: with Ruby this file is loaded before exe/wt (`ruby -r`), and
# native_build.sh compiles it together with exe/wt into a second binary, for the tests alone.
#
# WT_TEST_POINTS is a JSON list (WtCommand#wt_at writes it). Each item names a point in "at", alone or
# with its detail ("resolve.replace worktree"), and what happens there, in the process of wt:
#   "write": [file, text]   "remove": [path, ...]   "register": true (pairs.marker alone)
#   "kill": signal   "raise": message of a Wt::Error   "full": path, for an ENOSPC
# It happens every time, or only at the time "call". Each one that happens leaves its index in the
# file WT_TEST_FIRED: a test whose point was never reached proves nothing.
require "fileutils"
require "json"
require "wt"

module WtPoints
  # Taken out of the environment: the programs that wt starts must not reach the points.
  LIST = JSON.parse(ENV.delete("WT_TEST_POINTS") || "[]")
  FIRED = ENV.delete("WT_TEST_FIRED")
  COUNTS = Hash.new(0)

  def self.reach(name, detail = nil, &)
    LIST.each_with_index do |point, index|
      next unless point["at"] == name || point["at"] == "#{name} #{detail}"

      COUNTS[index] += 1
      next unless point["call"].nil? || point["call"] == COUNTS[index]

      File.write(FIRED, "#{index}\n", mode: "a")
      act(point, &)
    end
  end

  def self.act(point)
    if (write = point["write"])
      File.write(write[0], write[1])
    end
    point["remove"]&.each { FileUtils.rm_rf(it) }
    yield if point["register"]
    if point["kill"]
      Process.kill(point["kill"], Process.pid)
      # In a binary the signal reaches wt when wt waits, not when kill returns: without a pause what comes
      # after the point would be done first, and a test would not see that wt no longer holds signals back.
      sleep 0.2
    end
    raise Errno::ENOSPC, point["full"] if point["full"]
    raise Wt::Error, point["raise"] if point["raise"]
  end

  # Every file that wt opens, with its path, whatever method opens it. Not in a binary, which has no such call.
  unless RUBY_ENGINE == "spinel"
    module Opening
      def open(path, *, **, &)
        WtPoints.reach("file.open", path)
        super
      end
    end
    File.singleton_class.prepend(Opening)
  end

  module Resolve
    private

    def prepare(*)
      WtPoints.reach("resolve.prepare")
      super
    end

    def replace(entry, journal, side)
      WtPoints.reach("resolve.replace", side)
      super
      WtPoints.reach("resolve.replaced", side)
    end

    def finish(entry)
      WtPoints.reach("resolve.finish")
      super
    end
  end
  Wt::Resolve.prepend(Resolve)

  module ConflictRegistry
    def mark_analyzed(entry)
      WtPoints.reach("registry.mark_analyzed")
      super
    end

    def remove_journal(id)
      WtPoints.reach("registry.remove_journal")
      super
    end

    def withdraw(id)
      WtPoints.reach("registry.withdraw")
      super
    end
  end
  Wt::ConflictRegistry.prepend(ConflictRegistry)

  module Sync
    def run_locked(repository, config)
      WtPoints.reach("sync.run_locked", @all ? "all" : "pair")
      super
    end

    def compare_with_hub(worktree)
      WtPoints.reach("sync.compare_with_hub")
      super
    end

    private

    # The point sync.compare_reading comes before every reading of a replica, sync.compare_again before the
    # first one of the second round, see Manifest.
    def compare(worktrees)
      COUNTS["readings"] = worktrees.size + 2
      super
    ensure
      COUNTS.delete("readings")
    end
  end
  Wt::Sync.prepend(Sync)

  module Manifest
    def of(root, paths)
      if COUNTS.key?("readings")
        COUNTS["readings"] -= 1
        WtPoints.reach("sync.compare_reading")
        WtPoints.reach("sync.compare_again") if COUNTS["readings"].zero?
      end
      super
    end

    def states(root, paths)
      WtPoints.reach("manifest.states")
      super
    end

    # The same reading, of the hub.
    def states_and_blobs(root, paths)
      WtPoints.reach("manifest.states")
      super
    end
  end
  Wt::Manifest.singleton_class.prepend(Manifest)

  module Pairs
    def synchronize(pair, **)
      WtPoints.reach("pairs.synchronize")
      result = super
      WtPoints.reach("pairs.synchronized")
      result
    end

    def record(pair, **)
      WtPoints.reach("pairs.record")
      super
    end

    def keep_bases(paths)
      WtPoints.reach("pairs.keep_bases", paths.join(" "))
      super
    end

    def linked_worktree(dir)
      WtPoints.reach("pairs.linked_worktree")
      super
    end

    private

    def marker_path(worktree)
      path = super
      WtPoints.reach("pairs.marker_path")
      path
    end

    # #register reads the marker too: give the point a "call".
    def marker(worktree)
      WtPoints.reach("pairs.marker") { register(worktree) }
      super
    end

    def write_file(path, content)
      WtPoints.reach("pairs.write_file", File.basename(path))
      super
    end
  end
  Wt::Pairs.prepend(Pairs)

  module AtomicFile
    def replace(file, target, text, &)
      WtPoints.reach("atomic_file.replace", File.basename(file))
      super
    end
  end
  Wt::AtomicFile.singleton_class.prepend(AtomicFile)

  # Versions#clear deletes a directory that already left its place, tmp/history-<random>, and Prune a conflict
  # that already left the registry, conflicts/.new-<random>.
  module Removal
    def rm_r(list, **)
      WtPoints.reach("file_utils.rm_r", "history") if Dir.glob("history-*", base: list.to_s).any?
      WtPoints.reach("file_utils.rm_r", "conflict") if File.basename(list.to_s).start_with?(".new-")
      super
    end
  end
  FileUtils.singleton_class.prepend(Removal)

  # The merge helper, which Unison starts, has points of its own, by the environment that it inherits.
  # The helper of the file WT_TEST_PAUSE_PATH stops at WT_TEST_PAUSE_AT: "start", before it opens the lock of
  # its run, "merge", once it holds the shared flock of the run, before it reads the versions, or "end",
  # after its last look at the replicas, before Unison publishes the merge. There it
  # creates <WT_TEST_PAUSE_DIR>/paused and waits for <WT_TEST_PAUSE_DIR>/release: the test
  # acts at a known point instead of catching a short window. Without a release in 60 seconds the
  # helper exits with 1 and writes nothing. WT_TEST_PAUSE_PATH may hold more paths, one per line: the
  # helper of the second one uses paused1 and release1, and so on.
  #
  # With WT_TEST_CHANGE_FILE every helper adds a line to that file at WT_TEST_CHANGE_AT, as an agent
  # that never stops writing: also the second try of wt finds a change. With WT_TEST_CHANGE_LINES, a list of
  # indexes, each helper changes the next of those lines instead.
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

  module MergeHelper
    def run(args)
      MergePause.wait("start", args.first)
      super
    end

    private

    def merge(run_dir, replicas, path)
      MergePause.wait("merge", path)
      MergePause.change("merge")
      status = super
      MergePause.wait("end", path)
      MergePause.change("end")
      status
    end
  end
  Wt::MergeHelper.prepend(MergeHelper)

  # With Ruby the helper is a new process, which must load this file too; a binary runs itself.
  # Unison passes WT_EXE to the shell between double quotes, so a path with a space stays one word
  # (RUBYOPT would split it).
  unless RUBY_ENGINE == "spinel"
    module Unison
      def helper_env = super.merge("WT_EXE" => File.expand_path("wt_points_helper.rb", __dir__))
    end
    Wt::Unison.singleton_class.prepend(Unison)
  end
end
