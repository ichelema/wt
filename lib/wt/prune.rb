# frozen_string_literal: true

require "fileutils"
require "json"

module Wt
  # `wt prune` (WT_PLAN.md, section 3; ICH-883): deletes the copies of shared files that wt keeps in its
  # state and that no other command deletes: the closed conflicts, state/kept/ and state/merge-leftovers/,
  # and the hidden directories of the registry. It runs only when the user asks for it, under the lock of the
  # repository. The whole list comes first: when wt cannot read its own state it deletes nothing (decision
  # of the user of 2026-12-30).
  class Prune
    # A directory to delete. +kind+ is "conflict", "hidden" (what an interrupted command left in the
    # registry), "kept", "leftover", or "link" for a symbolic link in the place of one of them, whose target
    # stays. +paths+ are the shared files that it holds a copy of, as far as wt can tell; +worktree+ is the
    # replica of a conflict or of a leftover, +closed+ the time of a conflict.
    Item = Data.define(:dir, :kind, :id, :worktree, :paths, :closed)

    # An entry of the registry that stays: +reason+ is "open", "missing" (open, without a usable worktree),
    # "journal" (an interrupted `wt resolve`) or "invalid", with the message of the registry.
    Left = Data.define(:dir, :id, :worktree, :path, :reason, :message)

    # A deletion that failed; +dir+ holds what is still there.
    Failure = Data.define(:dir, :message)

    # +items+ are deleted, or would be with +dry_run+.
    Report = Data.define(:main, :dry_run, :items, :left, :failures, :code, :message)

    def initialize(dry_run: false)
      @dry_run = dry_run
    end

    def run
      Sync.locked { |repository, _config| prune(repository) }
    rescue SystemCallError => e
      raise Error, "cannot prune the state of wt: #{ConflictRegistry.text(e.message)}"
    end

    private

    def prune(repository)
      @repository = repository
      @registry = ConflictRegistry.new(repository)
      @failures = []
      items, left = conflicts
      items.concat(hidden, kept, leftovers)
      items = items.select { delete(it) } unless @dry_run
      Report.new(main: repository.main_worktree, dry_run: @dry_run, items:, left:, failures: @failures,
        code: @failures.empty? ? EXIT_OK : EXIT_ERROR, message: @failures.first&.message)
    end

    # The closed entries, and the ones that stay.
    def conflicts
      entries, invalid = @registry.entries
      pairs = Pairs.new(@repository)
      current = Status.current_pairs(@repository, pairs, pairs.all)
      items = []
      left = invalid.map { Left.new(dir: it.dir, id: nil, worktree: nil, path: nil, reason: "invalid", message: it.message) }
      entries.each do |entry|
        dir = File.join(@registry.dir, entry.id)
        if (reason = why_left(entry, current))
          left << Left.new(dir:, id: entry.id, worktree: entry.worktree, path: entry.path, reason:, message: nil)
        else
          items << item(dir, "conflict", id: entry.id, worktree: entry.worktree, paths: [entry.path], closed: entry.resolved)
        end
      end
      [items, left]
    end

    # Why +entry+ stays, or nil. An open one is missing by the rule of `wt conflicts`.
    def why_left(entry, current)
      return "journal" if @registry.journal?(entry.id)
      return unless entry.status == "open"

      current.key?(entry.pair) ? "open" : "missing"
    end

    def hidden = @registry.hidden.map { item(File.join(@registry.dir.b, it), "hidden") }

    # One directory for each pair that wt deleted, named after it (Pairs#discard).
    def kept
      children("kept").map { |dir| item(dir, "kept", id: ConflictRegistry.text(File.basename(dir)), paths: copies(dir)) }
    end

    # One directory for each leftover, with its metadata (Leftovers.move).
    def leftovers
      children("merge-leftovers").map do |dir|
        root, path = origin(dir)
        item(dir, "leftover", worktree: root, paths: [path].compact)
      end
    end

    def item(dir, kind, id: nil, worktree: nil, paths: [], closed: nil)
      kind, paths = "link", [] if File.symlink?(dir)
      Item.new(dir: ConflictRegistry.text(dir), kind:, id:, worktree:, paths:, closed:)
    end

    # What is in the directory +name+ of state/, as paths of bytes. A link in its place is an error: wt never
    # makes one, and what it points to is not of wt.
    def children(name)
      dir = File.join(@repository.state_dir, "state", name)
      raise Error, "#{dir} is not a directory: wt leaves it as it is" unless File.lstat(dir).directory?

      Dir.children(dir).map { File.join(dir.b, it.b) }.sort
    rescue Errno::ENOENT
      []
    end

    # The files below +dir+ of state/kept, relative to it. A directory that wt cannot list is deleted too.
    def copies(dir)
      name = File.basename(dir)
      Manifest.names(File.dirname(dir), [name]).filter_map do |path, entry|
        ConflictRegistry.text(path.delete_prefix("#{name}/")) unless entry == ["directory"]
      end
    rescue Error
      []
    end

    # The replica and the path of the leftover in +dir+, or nil: an interruption can leave it without its
    # metadata.
    def origin(dir)
      data = JSON.parse(File.read(File.join(dir, "metadata.json"))) if File.lstat(dir).directory?
      values = data.is_a?(Hash) ? data.values_at("root", "path") : []
      values.map { Pairs.decode(it) } if values.all? { it.is_a?(String) && Pairs.base64?(it) }
    rescue SystemCallError, JSON::ParserError, EncodingError
      nil
    end

    # Deletes +item+ and returns whether nothing of it is left. Its directories become writable first (section
    # 14, E67): a refusal there leaves an entry of the registry whole.
    def delete(item)
      dir = item.dir
      Leftovers.unlock(dir.b) if File.lstat(dir).directory?
      dir = @registry.withdraw(item.id) if item.kind == "conflict"
      FileUtils.rm_r(dir)
      true
    rescue SystemCallError => e
      name = (item.kind == "conflict") ? "#{dir} (conflict #{item.id})" : dir
      @failures << Failure.new(dir:, message: "cannot delete #{name}: #{ConflictRegistry.text(e.message)}")
      false
    end
  end
end
