# frozen_string_literal: true

module Wt
  # The Git repository around a directory: the main worktree, the linked worktrees and the shared state directory.
  class Repository
    Worktree = Data.define(:path, :head, :branch, :detached, :locked, :prunable) do
      # Git does not call prunable a locked worktree whose directory is gone, nor one whose directory
      # was made again as a plain directory: only the .git that links it to Git says it can be used.
      def usable? = !prunable && File.directory?(path) && File.exist?(File.join(path, ".git"))
    end

    attr_reader :toplevel, :git_common_dir, :worktrees, :runner

    def self.discover(dir = Portable.pwd, runner: Runner.new)
      git = lambda do |problem, *args|
        result = runner.run("git", *args, chdir: dir)
        raise Error, result.failure("#{problem}: #{dir}") unless result.success?

        result.stdout
      end
      git_common_dir = git.call("not a Git repository", "rev-parse", "--path-format=absolute", "--git-common-dir")
      records = parse_worktree_list(git.call("cannot list the Git worktrees", "worktree", "list", "--porcelain", "-z"))
      raise Error, "bare Git repositories are not supported: #{dir}" if records.first.key?("bare")

      toplevel = realpath(git.call("not inside a Git worktree", "rev-parse", "--show-toplevel").delete_suffix("\n"))
      worktrees = records.map { worktree(it) }
      check_layout(worktrees, toplevel, runner)
      new(toplevel:, git_common_dir: realpath(git_common_dir.delete_suffix("\n")), worktrees:, runner:,
        listed: records.drop(1).map { it.fetch("worktree") })
    end

    # File.realpath labels a name that is not valid UTF-8 as binary text, and Ruby refuses to join or
    # compare binary text with a UTF-8 name that is not ASCII. Every path keeps one encoding: the
    # one of the path that Git printed.
    def self.realpath(path) = File.realpath(path).force_encoding(path.encoding)

    # Git derives the first entry of the list from the common Git directory. In a submodule and with
    # a separate Git directory that entry is the Git directory itself; with a .git that is a symbolic
    # link it is another directory. The rules on the shared paths would then check the wrong place.
    def self.check_layout(worktrees, toplevel, runner)
      unless worktrees.any? { it.path == toplevel }
        raise Error, "Git does not list #{toplevel} among the worktrees of its repository"
      end

      main = worktrees.first.path
      top = runner.run("git", "rev-parse", "--show-toplevel", chdir: main)
      return if top.success? && realpath(top.stdout.delete_suffix("\n")) == main

      raise Error, "unsupported repository layout: #{main} is a Git directory, not the main worktree " \
                   "(submodule or separate Git directory)"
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
      Worktree.new(path: File.directory?(path) ? realpath(path) : path,
        head: record["HEAD"], branch: record["branch"], detached: record.key?("detached"),
        locked: record.key?("locked"), prunable: record.key?("prunable"))
    end

    # File.realpath of +path+, as bytes. The directory of a removed worktree is gone: then the real
    # path of the nearest directory above it that exists, followed by the rest of the path as it is
    # written. A symbolic link or a ".." is resolved only where it exists, as File.realpath does: a
    # "~", an empty name or a ".." after a missing name names no directory (section 14, E36).
    def self.real_path(path)
      File.realpath(path).b
    rescue SystemCallError
      parent = File.dirname(path)
      raise if parent == path

      File.join(real_path(parent), File.basename(path))
    end

    private_class_method :realpath, :check_layout, :parse_worktree_list, :worktree

    # +listed+ holds the paths of the linked worktrees as Git prints them: Worktree#path is the real
    # path, which differs when a symbolic link above the worktree changed after Git recorded it.
    def initialize(toplevel:, git_common_dir:, worktrees:, runner:, listed: [])
      @toplevel = toplevel
      @git_common_dir = git_common_dir
      @worktrees = worktrees
      @runner = runner
      @listed = listed
    end

    def main_worktree = worktrees.first.path

    def linked_worktrees = worktrees.drop(1)

    def usable_worktrees = worktrees.select(&:usable?)

    # Whether Git lists +path+ as a linked worktree, as it prints it or as its real path, compared
    # as bytes. A worktree that Git lists is not an orphan, prunable or locked as it may be (WT_PLAN.md, section 8).
    def listed?(path) = [*@listed, *linked_worktrees.map(&:path)].any? { it.b == path.b }

    def state_dir = File.join(git_common_dir, "unison")

    def config_path = File.join(state_dir, "config.yml")

    def lock_path = File.join(state_dir, "sync.lock")

    # One exclude file for every worktree of the repository.
    def exclude_path = File.join(git_common_dir, "info", "exclude")

    def git(*args, chdir: main_worktree) = runner.run("git", *args, chdir:)
  end
end
