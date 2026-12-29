# frozen_string_literal: true

module Wt
  # The rules on the shared paths of config.yml, and the one way in which wt changes them (WT_PLAN.md,
  # section 4; ICH-802 and ICH-803): `wt track`, `wt untrack` and `wt config edit` write with #change,
  # and `wt config validate` checks with .problems.
  class SharedPaths
    # config.yml is not the file that the command read.
    class Changed < Error; end

    # +paths+ are the shared paths now, +removed+ the lines that left the block of info/exclude and whose
    # paths Git no longer ignores. +left+ holds the open conflicts (ConflictRegistry::Entry) under a path that wt
    # could not synchronize any more: they stay open, and wt resolve refuses them.
    Change = Data.define(:paths, :exclude_file, :removed, :left) do
      # What the user must know after the change, whatever command made it.
      def lines
        [*[SharedPaths.removed_line(exclude_file, removed)].compact, *left.map do |entry|
          "The conflict #{entry.id} (#{ConflictRegistry.text(entry.path)}) stays in 'wt conflicts': wt could not synchronize " \
          "its path any more"
        end]
      end
    end

    # The path that an argument of the command line names, as config.yml holds it.
    def self.argument(text)
      path = text.dup.force_encoding(Encoding::UTF_8)
      return Config.normalize(path) if Config.path?(path)

      raise Error, "#{ConflictRegistry.text(path).inspect} cannot be a shared path: it must be UTF-8 text, not empty, without " \
                   "NUL bytes or line breaks"
    end

    def self.removed_line(file, removed)
      "Removed from #{file}: #{removed.join(", ")}. Git shows these paths again" if removed.any?
    end

    # Why wt sync would refuse each of +paths+, in any worktree that wt can use: the rules of the allowlist,
    # and a Git repository inside the path (decision of the user of 2026-12-13).
    def self.problems(paths, repository)
      roots = repository.usable_worktrees.map(&:path)
      paths.flat_map do |path|
        rejected = Allowlist.problems([path], repository, replicas: roots)
        rejected.any? ? rejected : roots.filter_map { nested(path, it) }
      end
    end

    def self.validate!(paths, repository)
      problems = problems(paths, repository)
      raise Error, ["invalid shared paths:", *problems].join("\n  ") if problems.any?
    end

    def self.nested(path, root)
      found = Manifest.git_entries(Manifest.names(root, [path])).first
      "#{path}: contains a Git repository (#{ConflictRegistry.text(found)} in #{root})" if found
    rescue Error => e
      "#{path}: #{e.message}"
    end

    private_class_method :nested

    def initialize(repository)
      @repository = repository
      @pairs = Pairs.new(repository)
    end

    # Makes +bytes+ the content of config.yml, whose content was +was+, and returns the Change. The caller
    # holds the lock. +label+ names the text in the errors. Every check comes before the first write.
    # config.yml is the last file: an interruption before it leaves the old configuration with the new
    # info/exclude, which wt doctor reports and the same command, run again, completes. The bases of the
    # pairs come first, limited to the old paths: that is true whatever happens after it.
    def change(was:, bytes:, label: @repository.config_path, check: true)
      file = @repository.config_path
      paths = Config.parse(bytes, label).paths
      SharedPaths.validate!(paths, @repository) if check
      old = old_paths(was)
      left = unresolvable(old, paths)
      hidden = check ? paths : hideable(paths)
      Excludes.plan(@repository.exclude_path, hidden)
      raise Error, "#{file} is not writable" unless File.writable?(file)
      raise Changed, "#{file} changed meanwhile: wt did not overwrite it" unless File.binread(file) == was

      @pairs.keep_bases(old)
      plan = Excludes.update(@repository.exclude_path, hidden)
      target = File.realpath(file).force_encoding(file.encoding)
      unless AtomicFile.replace(file, target, bytes) { File.binread(file) == was }
        raise Changed, "#{file} changed meanwhile: wt did not overwrite it; run 'wt init' to update #{@repository.exclude_path}"
      end
      forget_old_bases(paths)
      Change.new(paths:, exclude_file: @repository.exclude_path, removed: Excludes.shown(@repository, plan.removed), left:)
    end

    private

    # The shared paths before the change. A config.yml that is not valid does not say them: the pairs
    # know the ones of the last configuration that wt could read.
    def old_paths(was)
      Config.parse(was, @repository.config_path).paths
    rescue Error
      @pairs.trusted
    end

    # The +paths+ for the block of info/exclude when nobody checked them. One that wt sync refuses gets no new
    # line: Git would hide files that wt never synchronizes. A line that is there already stays.
    def hideable(paths)
      added = Excludes.plan(@repository.exclude_path, paths).added
      paths.reject { added.include?(Excludes.pattern(it)) && SharedPaths.problems([it], @repository).any? }
    end

    # A path that leaves takes its bases with it. When this write fails, the next command that reads the
    # new configuration does it.
    def forget_old_bases(paths)
      @pairs.keep_bases(paths)
    rescue Error
      nil
    end

    # The open conflicts under a path that is shared no longer. wt resolve writes only a shared path: such
    # an entry would stay open for ever, so it stops the change (decision of the user of 2026-12-22). It
    # does not when nothing can close it anyway: its worktree is gone, or wt can no longer synchronize
    # the path; the latter come back. A resolution that stopped halfway always stops the change: every
    # synchronization waits for it.
    def unresolvable(old, paths)
      registry = ConflictRegistry.new(@repository)
      return [] unless File.exist?(registry.dir)

      current = Status.current_pairs(@repository, @pairs, @pairs.all)
      entries = registry.entries.first.select do |entry|
        entry.status == "open" && current.key?(entry.pair) && Config.covered?(entry.path, old) && !Config.covered?(entry.path, paths)
      end
      interrupted = registry.interrupted.find { |entry| entries.any? { it.id == entry.id } }
      raise Error, Resolve.interrupted_message(@repository, interrupted, registry.journal(interrupted.id)) if interrupted

      broken = old.select { |path| entries.any? { Config.covered?(it.path, [path]) } && SharedPaths.problems([path], @repository).any? }
      left, open = entries.partition { Config.covered?(it.path, broken) }
      raise Error, open_conflicts(open) if open.any?

      left
    end

    def open_conflicts(entries)
      lines = entries.map do |entry|
        "  #{ConflictRegistry.text(entry.path)} (#{entry.id}): #{Output.resolve_command(entry.path, entry.worktree, "--manual")}"
      end
      ["there are open conflicts in a path that is no longer shared: resolve them, then run the command again", *lines].join("\n")
    end
  end
end
