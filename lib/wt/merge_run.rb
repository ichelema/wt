# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"

module Wt
  # The folder of one run of Unison with the merge preference: pairs/<id>/merge-<hex>/ (WT_PLAN.md,
  # section 5). The merge helper leaves there one record per file it was called for; wt reads them
  # after Unison, to tell a conflict that the helper recorded from an error of transfer (section 3).
  #
  # Every helper holds a shared flock on the file +lock+ of its run for its whole life. A helper
  # outlives a Unison killed with kill -9 and may still write NEW, a .unison.mergenew1-<name>, in
  # the hub: wt takes the exclusive flock before it removes a run, so that it moves the leftovers
  # of an interrupted merge only once no helper can write any more (decision of the user of 2026-12-15).
  class MergeRun
    PREFIX = "merge-"
    LOCK = "lock"
    RECORD = "record.json"

    # A helper of the run still holds its lock after the timeout: it may still write in the hub.
    HelperRunning = Class.new(Error)

    # A record of the helper. +kind+ is one of MergeHelper::KINDS, MERGED for a clean merge, or what
    # happened to a replica meanwhile: CHANGED or DELETED, and Unison published nothing (ICH-808).
    # +hub+ and +worktree+ are the SHA-256 of the versions the helper read; +base+ and +candidate+
    # the paths of their copies in the run, or nil.
    Record = Data.define(:path, :kind, :hub, :worktree, :base, :candidate) do
      def merged? = kind == MERGED

      def conflict? = ![MERGED, CHANGED, DELETED].include?(kind)
    end

    MERGED = "merged"
    CHANGED = "changed"
    DELETED = "deleted"

    # A record of the helper is a directory with this name, renamed from .new-<name> when complete.
    NAME = /\A\h{16}\z/

    attr_reader :dir

    # Creates the run in the directory of the pair.
    def self.open(pair_dir)
      dir = File.join(pair_dir, "#{PREFIX}#{SecureRandom.hex(8)}")
      Dir.mkdir(dir, 0o700)
      File.open(File.join(dir, LOCK), File::WRONLY | File::CREAT | File::EXCL, 0o600, &:close)
      new(dir)
    rescue SystemCallError => e
      FileUtils.rm_rf(dir) if dir
      raise Error, "cannot prepare the merge of the pair in #{pair_dir}: #{e.message}"
    end

    # Removes the runs that a killed wt left in the directory of every pair, once their helpers
    # are gone. Every command calls it under the lock of the repository, before it reads the replicas.
    # A directory or a lock that wt cannot read is skipped: no helper can open it either, and the
    # command reports the error where it reads that directory, for that pair alone. A run that wt
    # cannot remove stays: no run reads the records of another.
    def self.settle(pairs_dir, timeout:)
      children(pairs_dir).each do |pair|
        dir = File.join(pairs_dir, pair)
        children(dir).each do |name|
          next unless name.start_with?(PREFIX)

          run = new(File.join(dir, name))
          begin
            run.locked(timeout) { FileUtils.rm_rf(run.dir) }
          rescue SystemCallError
            next
          end
        end
      end
    end

    # The names in +dir+, or none when it is missing, is not a directory or cannot be read.
    def self.children(dir)
      Dir.children(dir)
    rescue SystemCallError
      []
    end

    private_class_method :children

    def initialize(dir)
      @dir = dir
    end

    # The records of the run by path, as bytes. A record that is not complete or not valid is left
    # out: its path stays an error of transfer, never a conflict (section 3).
    def records
      Dir.children(dir).select { it.match?(NAME) }.filter_map { read(File.join(dir, it)) }.to_h { [it.path.b, it] }
    rescue SystemCallError => e
      raise Error, "cannot read the records of the merge helper in #{dir}: #{e.message}"
    end

    # Waits for the helpers of the run, up to +timeout+ seconds, then removes the run. A run that
    # stays is an error: rm_rf would leave it without a word.
    def close(timeout:)
      locked(timeout) { FileUtils.rm_r(dir) }
    rescue Errno::ENOENT
      # Already gone.
    rescue SystemCallError => e
      raise Error, "cannot remove #{dir}: #{e.message}"
    end

    # Runs the block once no helper holds the lock of the run, waiting up to +timeout+ seconds, and
    # holds the exclusive lock while it runs. A helper that opened the lock earlier and takes its
    # shared flock only after the block finds the lock no longer at its path (MergeHelper), so the
    # run is removed under the lock: released before, the helper would get its flock and write NEW
    # after wt is gone.
    def locked(timeout)
      lock = begin
        File.open(File.join(dir, LOCK), File::RDONLY)
      rescue Errno::ENOENT
        # A run without its lock: a wt killed while it created the run, before any helper.
        return yield
      end
      begin
        unless Lock.exclusive(lock, timeout)
          raise HelperRunning, "a merge helper of an interrupted run is still running in #{dir} (waited #{timeout} seconds); " \
                       "nothing was synchronized"
        end

        yield
      ensure
        lock.close
      end
    end

    private

    def read(folder)
      data = JSON.parse(File.read(File.join(folder, RECORD)))
      return unless data.is_a?(Hash) && data["version"] == 1 && data["kind"].is_a?(String) && Pairs.base64?(data["path"])

      copy = ->(name) { File.join(folder, name) if data[name] == true }
      Record.new(path: Pairs.decode(data["path"]), kind: data["kind"], hub: data["hub"], worktree: data["worktree"],
        base: copy.call("base"), candidate: copy.call("candidate"))
    rescue JSON::ParserError, SystemCallError
      nil
    end
  end
end
