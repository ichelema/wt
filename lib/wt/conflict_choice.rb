# frozen_string_literal: true

module Wt
  # The open conflict that `wt resolve <file>` and `wt diff <file>` work on (ICH-742, criterion 1):
  # +file+ is the path as `wt sync` prints it, relative to the root of the replicas (decision of the
  # user of 2026-12-18). It only reads the registry of the conflicts and the pairs.
  class ConflictChoice
    # +worktree+ is the argument of --worktree, or nil; +command+ the name of the command, for the
    # lines that name the worktree.
    def initialize(repository, registry, pairs, file, worktree:, command:)
      @repository = repository
      @registry = registry
      @pairs = pairs
      @file = file
      @worktree = worktree
      @command = command
    end

    # The open entry of the file in the pair that the command names, and the pair: the pair of the
    # current worktree, or of --worktree as `wt status --worktree` reads it. The main worktree has no
    # pair: there the worktree must be named. An entry whose pair has no usable worktree cannot be
    # chosen.
    def select
      entries, invalid = @registry.entries
      mine = entries.select { it.path.b == @file.b }
      open = mine.select { it.status == "open" }
      registered = @pairs.all
      current = Status.current_pairs(@repository, @pairs, registered)
      live = open.select { current.key?(it.pair) }
      scope = if @worktree then Status.target(@repository, @worktree, registered).first
      elsif @repository.toplevel.b != @repository.main_worktree.b then @repository.toplevel
      end
      unless scope
        raise Error, gone(open.first) if live.empty? && open.any?
        raise Error, absent(mine, invalid, "") if live.empty?

        commands = live.map { "  #{Output.conflict_command(@command, @file, it.worktree)}" }
        raise UsageError, ["#{text(@file)} is in conflict in a linked worktree: name it with --worktree", *commands].join("\n")
      end
      entry = live.find { current[it.pair].b == scope.b }
      return [entry, pair_of(entry)] if entry

      missing = open.find { it.worktree.b == scope.b }
      raise Error, gone(missing) if missing

      if live.any?
        raise Error, "no open conflict for #{text(@file)} in #{text(scope)}; it is open in " \
                     "#{live.map { text(it.worktree) }.join(", ")}: name that worktree with --worktree"
      end
      raise Error, absent(mine, invalid, " in #{text(scope)}")
    end

    private

    def text(value) = ConflictRegistry.text(value)

    # An open entry whose pair has no usable worktree, which no action can resolve.
    def gone(entry)
      "the conflict of #{text(@file)} (#{entry.id}) belongs to pair #{entry.pair}, which has no usable " \
        "worktree (removed, prunable, moved or created again)"
    end

    def pair_of(entry)
      @pairs.find(entry.worktree) or raise Error, "#{text(entry.worktree)} is no longer the worktree of pair #{entry.pair}"
    end

    def absent(mine, invalid, where)
      message = if mine.any? { it.status == "resolved" } then "the conflict of #{text(@file)}#{where} is already resolved"
      else "no open conflict for #{text(@file)}#{where}"
      end
      invalid.any? ? "#{message}; 'wt conflicts' lists entries that wt cannot read" : message
    end
  end
end
