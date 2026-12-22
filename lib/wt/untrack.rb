# frozen_string_literal: true

module Wt
  # `wt untrack <path>` (WT_PLAN.md, sections 3 and 4; ICH-803): takes a path out of the shared paths and
  # out of the block of info/exclude. The files stay in every worktree. The rules of the allowlist do not
  # count: a path that they refuse now must be able to leave (reading N of the plan, 2026-12-22).
  class Untrack
    def initialize(path)
      @path = SharedPaths.argument(path)
    end

    # The lines to show.
    def run
      Sync.locked do |repository, _config|
        bytes = Config.read(repository.config_path)
        text = ConfigText.new(bytes, repository.config_path)
        check(text.paths)
        different = different_copies(repository)
        change = SharedPaths.new(repository).change(was: bytes, bytes: text.remove(@path), check: false)
        ["Removed #{@path} from the shared paths in #{repository.config_path}. Its files stay in every worktree",
          *change.lines, git_line(repository), *different,
          "wt synchronized nothing: run 'wt sync --all' for the paths that stay shared"]
      end
    rescue SystemCallError => e
      raise Error, "cannot change the shared paths: #{e.message}"
    end

    private

    def check(paths)
      outer = paths.find { Config.covered?(@path, [it]) }
      raise Error, "#{@path} is not a shared path: 'wt tracked' lists them" unless outer
      raise Error, "#{@path} is inside the shared path #{outer}: wt cannot leave out a part of it" if outer != @path
      raise Error, "#{@path} is the only shared path, and the list cannot be empty" if paths.size == 1
    end

    # What Git does now with the copies in a linked worktree (section 14, E40).
    def git_line(repository)
      return "'git worktree remove' refuses a worktree that holds #{@path}" unless Excludes.ignored?(repository, @path)

      "Another rule of Git still ignores #{@path}: 'git worktree remove' deletes its copy in the worktree without a warning"
    end

    # The files under the path that are not the same in the main worktree and in a linked one: from now
    # on each version stays where it is. A replica that wt cannot read says nothing.
    def different_copies(repository)
      pairs = Pairs.new(repository)
      hub = Manifest.of(repository.main_worktree, [@path])
      Status.current_pairs(repository, pairs, pairs.all).values.filter_map do |worktree|
        copy = Manifest.of(worktree, [@path])
        names = (hub.keys | copy.keys).reject { hub[it] == copy[it] || [hub[it], copy[it]].include?(["directory"]) }
        "Not the same in #{worktree}: #{names.sort.map { ConflictRegistry.text(it) }.join(", ")}" if names.any?
      end
    rescue Error
      []
    end
  end
end
