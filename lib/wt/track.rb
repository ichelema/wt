# frozen_string_literal: true

module Wt
  # `wt track <path>` (WT_PLAN.md, sections 3 and 4; ICH-803): adds a path to the shared paths, after the
  # checks of a synchronization in every worktree. It writes config.yml and the block of info/exclude,
  # never the index of Git, and synchronizes nothing.
  class Track
    TRACKED = /: (is tracked by Git|contains files tracked by Git)/

    def initialize(path)
      @path = SharedPaths.argument(path)
    end

    # The lines to show.
    def run
      Sync.locked do |repository, _config|
        bytes = Config.read(repository.config_path)
        paths = Config.parse(bytes, repository.config_path).paths
        next covered(repository, paths) if Config.covered?(@path, paths)

        check(repository)
        change = SharedPaths.new(repository).change(was: bytes, bytes: ConfigText.new(bytes, repository.config_path).add(@path))
        inside = paths - change.paths
        ["Added #{@path} to the shared paths in #{repository.config_path}",
          *("It takes the place of #{inside.join(", ")}" if inside.any?),
          *change.lines,
          "Run 'wt sync --all' to bring it to every worktree"]
      end
    rescue SystemCallError => e
      raise Error, "cannot change the shared paths: #{e.message}"
    end

    private

    # Nothing is written, not even an exclusion that a change by hand left out.
    def covered(repository, paths)
      outer = paths.find { Config.covered?(@path, [it]) }
      stale = Excludes.plan(repository.exclude_path, paths).changed
      [(outer == @path) ? "#{@path} is already a shared path" : "#{@path} is already shared: it is inside #{outer}",
        *("The lines of wt in #{repository.exclude_path} are not up to date: run 'wt init'" if stale)]
    end

    # The rules on the new path alone come first: their reason is worth more than the form of config.yml.
    def check(repository)
      SharedPaths.validate!([@path], repository)
    rescue Error => e
      raise unless e.message.match?(TRACKED) && !File.exist?(File.join(repository.main_worktree, @path, ".git"))

      raise Error, "#{e.message}\nTake it out of Git first, there: 'git rm -r --cached -- #{Output.escape(@path)}', then commit"
    end
  end
end
