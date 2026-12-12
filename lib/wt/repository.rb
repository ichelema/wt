# frozen_string_literal: true

module Wt
  # The Git repository around a directory: the main worktree, the linked worktrees and the shared state directory.
  class Repository
    Worktree = Data.define(:path, :head, :branch, :detached, :locked, :prunable) do
      # Git does not call prunable a locked worktree whose directory is gone.
      def usable? = !prunable && File.directory?(path)
    end

    attr_reader :toplevel, :git_common_dir, :worktrees, :runner

    def self.discover(dir = Dir.pwd, runner: Runner.new)
      git = lambda do |problem, *args|
        result = runner.run("git", *args, chdir: dir)
        raise Error, "#{problem}: #{dir}" unless result.success?

        result.stdout
      end
      git_common_dir = git.call("not a Git repository", "rev-parse", "--path-format=absolute", "--git-common-dir")
      records = parse_worktree_list(git.call("cannot list the Git worktrees", "worktree", "list", "--porcelain", "-z"))
      raise Error, "bare Git repositories are not supported: #{dir}" if records.first.key?("bare")

      toplevel = git.call("not inside a Git worktree", "rev-parse", "--show-toplevel")
      new(toplevel: File.realpath(toplevel.delete_suffix("\n")),
          git_common_dir: File.realpath(git_common_dir.delete_suffix("\n")),
          worktrees: records.map { worktree(it) }, runner:)
    end

    # Every attribute ends with a NUL and every record with one more. The split works on bytes:
    # String#split raises on a path that is not valid UTF-8.
    def self.parse_worktree_list(output)
      output.b.split("\0\0").map do |record|
        record.split("\0").to_h { it.force_encoding(output.encoding).partition(" ").values_at(0, 2) }
      end
    end

    def self.worktree(record)
      path = record.fetch("worktree")
      Worktree.new(path: File.directory?(path) ? File.realpath(path) : path,
                   head: record["HEAD"], branch: record["branch"], detached: record.key?("detached"),
                   locked: record.key?("locked"), prunable: record.key?("prunable"))
    end

    private_class_method :parse_worktree_list, :worktree

    def initialize(toplevel:, git_common_dir:, worktrees:, runner:)
      @toplevel = toplevel
      @git_common_dir = git_common_dir
      @worktrees = worktrees
      @runner = runner
    end

    def main_worktree = worktrees.first.path

    def linked_worktrees = worktrees.drop(1)

    def usable_worktrees = worktrees.select(&:usable?)

    def state_dir = File.join(git_common_dir, "unison")

    def config_path = File.join(state_dir, "config.yml")

    def lock_path = File.join(state_dir, "sync.lock")

    # One exclude file for every worktree of the repository.
    def exclude_path = File.join(git_common_dir, "info", "exclude")

    def git(*args, chdir: main_worktree) = runner.run("git", *args, chdir:)
  end
end
