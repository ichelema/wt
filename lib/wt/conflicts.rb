# frozen_string_literal: true

module Wt
  # `wt conflicts` (WT_PLAN.md, section 3): the open entries of the registry of the conflicts. In a
  # linked worktree the entries of its pair; in the main worktree, or with --all, every entry;
  # --worktree names the pair as `wt status --worktree` does. Like `wt list` it only reads: no lock,
  # no Unison, no write. It exits with 0 also when conflicts are open: 10 stays with `wt sync` and
  # `wt status`; 20 when the registry or an entry cannot be read (the other entries are listed).
  class Conflicts
    # An open entry (ConflictRegistry::Entry); +missing+: its pair is not the pair of a usable
    # worktree, as `wt status` and `wt list` decide it.
    Row = Data.define(:entry, :missing)

    Report = Data.define(:main, :rows, :errors, :code, :message)

    def initialize(all: false, worktree: nil)
      @all = all
      @worktree = worktree
    end

    def run
      # Dir.pwd raises when the current directory was removed.
      repository = Repository.discover(Dir.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      list(repository)
    rescue SystemCallError => e
      raise Error, "cannot list the conflicts: #{e.message}"
    end

    private

    # The entries first, then the registry of the pairs: an entry exists only after its pair was
    # registered, so a pair registered in between cannot look missing.
    def list(repository)
      @repository = repository
      entries, invalid = ConflictRegistry.new(repository).entries
      pairs = Pairs.new(repository)
      registered = pairs.all
      current = current_pairs(pairs, registered)
      scope = scope(registered, current)
      rows = entries.filter_map do |entry|
        next if entry.status != "open" || (scope && entry.pair != scope)

        Row.new(entry:, missing: !current.include?(entry.pair))
      end
      errors = invalid.map(&:message)
      Report.new(main: repository.main_worktree, rows:, errors:, code: errors.empty? ? EXIT_OK : EXIT_ERROR,
        message: errors.first)
    end

    # The id of the pair to list, or nil for every pair. A worktree without a pair lists nothing.
    def scope(registered, current)
      if @worktree
        target, = Status.target(@repository, @worktree, registered)
        pair_of(target, registered, current) || ""
      elsif !@all && @repository.toplevel != @repository.main_worktree
        pair_of(@repository.toplevel, registered, current) || ""
      end
    end

    # The current pair of +worktree+, or else the registered one for its path (a missing worktree).
    def pair_of(worktree, registered, current)
      current.find { |_, path| path.b == worktree.b }&.first || registered.find { it.worktree.b == worktree.b }&.id
    end

    # The pairs whose worktree is the registered instance, by id, as `wt status` finds them. A pair
    # whose marker wt cannot read stays: its worktree is there, only unverifiable.
    def current_pairs(pairs, registered)
      @repository.linked_worktrees.select(&:usable?).filter_map do |worktree|
        pair = begin
          pairs.find(worktree.path)
        rescue Error
          registered.find { it.worktree.b == worktree.path.b }
        end
        [pair.id, pair.worktree] if pair
      end.to_h
    end
  end
end
