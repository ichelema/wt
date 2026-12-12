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
      return "is an absolute path" if path.start_with?("/")

      segments = path.split("/").reject { it.empty? || it == "." }
      return "is the whole repository" if segments.empty?
      return "has a '..' segment" if segments.include?("..")
      return "has a '.git' segment" if segments.any? { it.casecmp?(".git") }

      relative = segments.join("/")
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

    def self.worktree_rejection(relative, repository)
      prefix = "#{repository.main_worktree}/"
      inside = repository.linked_worktrees
                         .filter_map { it.path.delete_prefix(prefix) if it.path.start_with?(prefix) }
                         .find { it == relative || it.start_with?("#{relative}/") }
      "contains the worktree #{inside}" if inside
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
