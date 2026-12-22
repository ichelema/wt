# frozen_string_literal: true

module Wt
  # Checks the synchronized paths against the main worktree. It only reads: no file and no Git index changes.
  #
  # The rules on disk and on the Git index hold in every replica of a synchronization: a branch of a
  # linked worktree may track a path that the main worktree does not. +replicas+ are the worktrees
  # to check; the main worktree comes first, and its problems keep the plain wording.
  module Allowlist
    # The two reasons that `git rm --cached` removes (Track).
    TRACKED = "is tracked by Git"
    TRACKED_INSIDE = "contains files tracked by Git"

    def self.problems(paths, repository, replicas: [repository.main_worktree])
      paths.filter_map do |path|
        reason = rejection(path, repository, replicas)
        "#{path}: #{reason}" if reason
      end
    end

    def self.validate!(paths, repository, replicas: [repository.main_worktree])
      problems = problems(paths, repository, replicas:)
      return paths if problems.empty?

      raise Error, ["invalid paths in the allowlist:", *problems].join("\n  ")
    end

    def self.rejection(path, repository, replicas)
      # The same reading of the path as the configuration: "link/" cannot get around the symlink rule.
      relative = Config.normalize(path)
      return "is an absolute path" if relative.start_with?("/")
      return "is the whole repository" if relative == "."

      segments = relative.split("/")
      return "has a '..' segment" if segments.include?("..")
      return "has a '.git' segment" if segments.any? { it.casecmp?(".git") }

      # The directories above the path and the path itself: "a/b/c" gives "a", "a/b" and "a/b/c".
      prefixes = segments.each_index.map { segments[..it].join("/") }
      main = repository.main_worktree
      on_disk_rejection(relative, prefixes, main) ||
        worktree_rejection(relative, repository) ||
        tracked_rejection(relative, prefixes, repository, main) ||
        replica_rejection(relative, prefixes, repository, replicas - [main])
    end

    def self.replica_rejection(relative, prefixes, repository, roots)
      roots.each do |root|
        reason = on_disk_rejection(relative, prefixes, root) || tracked_rejection(relative, prefixes, repository, root)
        return "#{reason} in #{root}" if reason
      end
      nil
    end

    # A path that does not exist yet is valid. The content of a directory is not inspected.
    def self.on_disk_rejection(relative, prefixes, main_worktree)
      link = prefixes.find { File.symlink?(File.join(main_worktree, it)) }
      return (link == relative) ? "is a symbolic link" : "is inside the symbolic link #{link}" if link

      special = prefixes.find do
        full = File.join(main_worktree, it)
        File.exist?(full) && !File.file?(full) && !File.directory?(full)
      end
      return unless special

      (special == relative) ? "is a special file" : "is inside the special file #{special}"
    end

    # A shared path and a worktree must not overlap in either direction: a path around a worktree
    # would copy the worktree, and a path inside one would copy its files into the others. The same
    # path is shared in every worktree, so every worktree is checked against the ones nested in it.
    def self.worktree_rejection(relative, repository)
      roots = repository.worktrees.map(&:path)
      roots.each do |root|
        shared = File.join(root, relative)
        roots.each do |other|
          next unless other.start_with?("#{root}/")

          # Below the main worktree the short name is enough; elsewhere only the full path says where.
          name = (root == repository.main_worktree) ? other.delete_prefix("#{root}/") : other
          return "contains the worktree #{name}" if other == shared || other.start_with?("#{shared}/")
          return "is inside the worktree #{name}" if shared.start_with?("#{other}/")
        end
      end
      nil
    end

    # Git lists nothing below a submodule or below a tracked file, so it is asked also about the
    # directories above the path: one that is itself in the list is an entry of the index.
    def self.tracked_rejection(relative, prefixes, repository, root)
      result = repository.git("--literal-pathspecs", "ls-files", "-z", "--", *prefixes, chdir: root)
      # Without the list, a tracked path would pass as untracked.
      raise Error, result.failure("cannot list the files tracked by Git in #{root}") unless result.success?

      # Compared as bytes: a tracked name may not be valid UTF-8.
      tracked = result.stdout.b.split("\0")
      entry = prefixes.find { tracked.include?(it.b) }
      return (entry == relative) ? TRACKED : "is inside #{entry}, which is tracked by Git" if entry

      TRACKED_INSIDE if tracked.any? { it.start_with?("#{relative}/".b) }
    end

    private_class_method :rejection, :replica_rejection, :on_disk_rejection, :worktree_rejection, :tracked_rejection
  end
end
