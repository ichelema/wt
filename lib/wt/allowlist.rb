# frozen_string_literal: true

module Wt
  # Checks the synchronized paths against the main worktree. It only reads: no file and no Git index changes.
  module Allowlist
    def self.problems(paths, repository)
      paths.filter_map do |path|
        reason = rejection(path, repository)
        "#{path}: #{reason}" if reason
      end
    end

    def self.validate!(paths, repository)
      problems = problems(paths, repository)
      return paths if problems.empty?

      raise Error, ["invalid paths in the allowlist:", *problems].join("\n  ")
    end

    def self.rejection(path, repository)
      # The same reading of the path as the configuration: "link/" cannot get around the symlink rule.
      relative = Config.normalize(path)
      return "is an absolute path" if relative.start_with?("/")
      return "is the whole repository" if relative == "."

      segments = relative.split("/")
      return "has a '..' segment" if segments.include?("..")
      return "has a '.git' segment" if segments.any? { it.casecmp?(".git") }

      on_disk_rejection(relative, segments, repository.main_worktree) ||
        worktree_rejection(relative, repository) ||
        tracked_rejection(relative, repository)
    end

    # A path that does not exist yet is valid. The content of a directory is not inspected.
    def self.on_disk_rejection(relative, segments, main_worktree)
      link = segments.each_index.map { segments[..it].join("/") }
                     .find { File.symlink?(File.join(main_worktree, it)) }
      return link == relative ? "is a symbolic link" : "is inside the symbolic link #{link}" if link

      full = File.join(main_worktree, relative)
      "is a special file" if File.exist?(full) && !File.file?(full) && !File.directory?(full)
    end

    # A shared path and a linked worktree must not overlap in either direction: a path around a
    # worktree would copy the worktree, and a path inside one would copy its files into the others.
    def self.worktree_rejection(relative, repository)
      prefix = "#{repository.main_worktree}/"
      worktrees = repository.linked_worktrees.filter_map { it.path.delete_prefix(prefix) if it.path.start_with?(prefix) }
      inside = worktrees.find { it == relative || it.start_with?("#{relative}/") }
      return "contains the worktree #{inside}" if inside

      around = worktrees.find { relative.start_with?("#{it}/") }
      "is inside the worktree #{around}" if around
    end

    def self.tracked_rejection(relative, repository)
      result = repository.git("--literal-pathspecs", "ls-files", "-z", "--", relative)
      # Without the list, a tracked path would pass as untracked.
      unless result.success?
        raise Error, result.failure("cannot list the files tracked by Git in #{repository.main_worktree}")
      end
      return if result.stdout.empty?

      result.stdout == "#{relative}\0" ? "is tracked by Git" : "contains files tracked by Git"
    end

    private_class_method :rejection, :on_disk_rejection, :worktree_rejection, :tracked_rejection
  end
end
