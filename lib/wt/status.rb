# frozen_string_literal: true

module Wt
  # `wt status` (WT_PLAN.md, section 3): the last result of every pair, the worktrees that are not
  # registered or are missing, and the pending changes, without propagating anything. The pending
  # changes are the simulation of `wt sync --dry-run`, which runs on a copy of the archives (section
  # 14, E34): the replicas, the archives, the registry and the results stay as they are.
  #
  # A conflict or an error is known when the last result of a pair says so or the simulation finds
  # it now; the exit code is the worse of the two. A missing pair is shown with its last result, which
  # does not count: nothing can bring that worktree back (decisions of the user of 2026-12-13).
  class Status
    # A usable worktree that Git lists: +id+ and +last+ are its pair and the last result of the pair,
    # or nil; +live+ is the simulation (Sync::PairReport), nil when a refusal stopped it.
    Entry = Data.define(:worktree, :id, :last, :live)

    # A registered pair without its worktree (removed, prunable, moved or created again on the same path),
    # or a worktree that Git lists but that cannot be used, with no pair (+id+ nil). +orphan+: Git no
    # longer lists the worktree, so the next command that writes deletes the pair (WT_PLAN.md, section 8).
    Missing = Data.define(:worktree, :id, :last, :orphan)

    # +errors+ are the messages of what stopped a part of the report: a refusal before Unison, an
    # unreadable results.json, after which +results+ is false: no last result is known. +message+
    # explains a code other than 0.
    # +leftovers+ are the leftovers of an interrupted merge that the simulation found.
    Report = Data.define(:main, :entries, :unregistered, :missing, :errors, :results, :code, :message, :leftovers) do
      # SyncReport words the simulated pairs as a simulation.
      def dry_run = true
    end

    LAST_CODES = {"ok" => EXIT_OK, "conflict" => EXIT_CONFLICT, "error" => EXIT_ERROR, "changed" => EXIT_NOT_CONVERGED}.freeze

    # +worktree+ limits the report and the exit code to the pair of that worktree (--worktree).
    def initialize(worktree: nil)
      @worktree = worktree
    end

    # The registered pairs that are not the pair of a usable worktree (+current+ holds their ids),
    # with their last result. Shared with `wt list`, so that the two commands show the same pairs.
    def self.gone(registered, current, orphans, results)
      registered.reject { current.include?(it.id) }.map do
        Missing.new(worktree: it.worktree, id: it.id, last: results[it.id], orphan: orphans.include?(it.id))
      end
    end

    # The worktree that --worktree names, as Git or the registry spells it, and whether it is a
    # usable linked worktree. The path is compared as a real path, like the paths of Git and of the
    # registry (section 14, E36), and as bytes: a name may not be valid UTF-8. Shared with `wt conflicts`.
    def self.target(repository, argument, registered)
      given = Repository.real_path(argument.b)
      shown = argument.dup.force_encoding(Encoding::UTF_8)
      main = repository.main_worktree
      raise Error, "the main worktree has no pair: #{shown}" if given.b == main.b

      linked = repository.linked_worktrees.find { it.path.b == given.b }
      return [linked.path, linked.usable?] if linked

      pair = registered.find { it.worktree.b == given.b }
      return [pair.worktree, false] if pair

      raise Error, "not a linked worktree of #{main}: #{shown}"
    end

    # The pairs whose worktree is the registered instance, by id, in the order of Git. A pair whose
    # marker wt cannot read is kept, from the registry: its worktree is there, only unverifiable,
    # and the simulation reports the error. Shared with `wt conflicts`, which calls the others missing.
    def self.current_pairs(repository, pairs, registered)
      repository.linked_worktrees.select(&:usable?).filter_map do |worktree|
        pair = begin
          pairs.find(worktree.path)
        rescue Error
          registered.find { it.worktree.b == worktree.path.b }
        end
        [pair.id, pair.worktree] if pair
      end.to_h
    end

    def run
      Sync.locked { |repository, config| status(repository, config) }
    rescue SystemCallError => e
      raise Error, "cannot read the status: #{e.message}"
    end

    private

    def status(repository, config)
      @repository = repository
      @pairs = Pairs.new(repository)
      registered = @pairs.all
      errors = []
      results = begin
        @pairs.results
      rescue Error => e
        errors << e.message
        nil
      end
      target, usable = @worktree ? Status.target(repository, @worktree, registered) : [nil, true]
      live = if usable
        begin
          Sync.new(all: target.nil?, dry_run: true, worktree: target).run_locked(repository, config)
        rescue Error => e
          errors << e.message
          nil
        end
      end
      current = Status.current_pairs(repository, @pairs, registered)
      last = ->(id) { id && results&.[](id) }
      entries = (live&.pairs || []).map do |report|
        # A pair that the simulation could not verify has no id in its report: the registry has it.
        id = report.id || current.find { |_, worktree| same?(worktree, report.worktree) }&.first
        Entry.new(worktree: report.worktree, id:, last: last.call(id), live: report)
      end
      # A pair the simulation did not run keeps its last result: a refusal stopped every pair, or
      # D14 found files of its own in a worktree whose pair never saved a base.
      current.each do |id, worktree|
        entries << Entry.new(worktree:, id:, last: last.call(id), live: nil) unless entries.any? { it.id == id }
      end
      missing = missing(registered, current, results || {})
      if target
        entries.select! { same?(it.worktree, target) }
        missing.select! { same?(it.worktree, target) }
      end
      # An entry that is not valid is an error of its pair, when the pair is shown and present.
      entries.each { errors << it.last.message if it.last.is_a?(Pairs::InvalidResult) }
      finish(entries:, unregistered: live&.unregistered || [], missing:, errors:, live:, results: !results.nil?)
    end

    def missing(registered, current, results)
      gone = Status.gone(registered, current.keys, @pairs.orphans.map(&:id), results)
      unusable = @repository.linked_worktrees.reject(&:usable?).map(&:path).reject do |path|
        registered.any? { same?(it.worktree, path) }
      end
      gone + unusable.map { Missing.new(worktree: it, id: nil, last: nil, orphan: false) }
    end

    def same?(path, other) = path.b == other.b

    def finish(entries:, unregistered:, missing:, errors:, live:, results:)
      codes = entries.filter_map { LAST_CODES[it.last.outcome] if it.last.is_a?(Pairs::Result) }
      code = [*codes, live&.code || EXIT_OK, errors.any? ? EXIT_ERROR : EXIT_OK].max_by { Resolve::RANK.index(it) }
      message = if errors.any? then errors.first
      elsif code == EXIT_OK then nil
      elsif live&.code == code then live.message
      elsif code == EXIT_ERROR then "the last synchronization of a pair ended with an error"
      elsif code == EXIT_NOT_CONVERGED then "a shared file changed during the last synchronization of a pair: run 'wt sync' again"
      else "the last synchronization of a pair ended with a conflict"
      end
      Report.new(main: @repository.main_worktree, entries:, unregistered:, missing:, errors:, results:, code:, message:,
        leftovers: live&.leftovers || [])
    end
  end
end
