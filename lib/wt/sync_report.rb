# frozen_string_literal: true

module Wt
  # The output of `wt sync`: one line per event in the format of WT_PLAN.md, section 5, or one JSON
  # document. --quiet keeps only what needs an action: conflicts, errors, files that changed meanwhile,
  # warnings, worktrees to attach.
  # `wt status` uses the lines of a pair and of the worktrees to attach.
  module SyncReport
    # What happens to an orphan pair, which `wt status` and a simulation show (WT_PLAN.md, section 8).
    NEXT_SYNC_DELETES = "the next wt sync deletes it"

    def self.lines(report, quiet:)
      lines = report.warnings.map { "[WARNING] #{it}" } + leftover_lines(report, quiet) + deleted_lines(report, report.deleted, quiet)
      lines.concat(report.pairs.flat_map { pair_lines(report, it, quiet) })
      lines.concat(unregistered_lines(report))
      unless quiet
        report.orphans.each do |pair|
          lines << "[MISSING] #{short_name(report, pair.worktree)}: pair #{pair.id} has no worktree that Git lists; " \
                   "#{NEXT_SYNC_DELETES}"
        end
        report.skipped.each { lines << "[SKIPPED] #{short_name(report, it)}: missing or prunable worktree, not synchronized" }
        lines << "All replicas hold the same files after #{report.passes} #{(report.passes == 1) ? "pass" : "passes"}" if report.converged
      end
      lines
    end

    def self.json(report)
      {
        ok: report.code == EXIT_OK, code: report.code, all: report.all, dry_run: report.dry_run,
        passes: report.passes, converged: report.converged, message: report.message,
        pairs: report.pairs.map do |pair|
          {
            worktree: pair.worktree, id: pair.id, registered: pair.registered, would_register: pair.would_register,
            outcome: pair.outcome,
            conflicts: pair.conflicts.map { |path, reason, id| conflict_json(pair, path, reason, id) },
            errors: pair.errors.map { |path, reason| {path:, reason:} },
            pending: pair.pending.map { |path, change| {path:, change:} }
          }
        end,
        unregistered: report.unregistered.map { unregistered_json(it) },
        skipped: report.skipped.map { {worktree: it, reason: "missing or prunable worktree"} },
        deleted: report.deleted.map do |entry|
          {worktree: entry.worktree, id: entry.id, reason: entry.reason, error: entry.error,
           kept: entry.kept.map { |path| {path:, copy: entry.copy(path)} }}
        end,
        orphans: report.orphans.map { {worktree: it.worktree, id: it.id} },
        leftovers: leftovers_json(report.leftovers), warnings: report.warnings
      }
    end

    # The leftovers of an interrupted merge that the command moved out of the replicas, or that a
    # simulation found (WT_PLAN.md, section 7). They need no action: --quiet leaves them out. wt sync
    # does not touch a worktree that stays unregistered: wt attach moves its leftovers.
    def self.leftover_lines(report, quiet)
      return [] if quiet

      report.leftovers.map do |leftover|
        where = if leftover.moved_to then " moved to #{leftover.moved_to}"
        elsif report.unregistered.any? { it.worktree.b == leftover.root.b } then "; wt attach moves it"
        else "; wt sync moves it"
        end
        "[LEFTOVER] #{short_name(report, leftover.root)}: #{leftover.path}#{where}"
      end
    end

    # A conflict of the registry gets the command that shows it to the agent (WT_PLAN.md, section 5);
    # one without an id has no entry that `wt resolve` could find. `wt status` uses it too.
    def self.conflict_json(pair, path, reason, id) = {path:, reason:, id:, action: (resolve_action(pair, path) if id)}

    def self.resolve_action(pair, path) = Output.resolve_command(path, pair.worktree, "--manual")

    def self.leftovers_json(leftovers) = leftovers.map { {root: it.root, path: it.path, moved_to: it.moved_to} }

    DELETED_REASONS = {"orphan" => "its worktree is no longer listed by Git", "retired" => "replaced by a new registration",
                       "removed" => "its worktree was removed"}.freeze

    # The state of the pairs that the command deleted (WT_PLAN.md, section 8). A deletion that failed
    # is an error, which --quiet keeps. After a deletion, the copies kept for the files that the last
    # run of its pair deleted in the hub (ICH-738, A3).
    def self.deleted_lines(report, deleted, quiet)
      deleted.flat_map do |entry|
        name = entry.worktree ? short_name(report, entry.worktree) : "pairs/#{entry.id}"
        line = if entry.error then "[ERROR] #{name}: #{entry.error}"
        elsif quiet then nil
        elsif entry.worktree then "[DELETED] #{name}: pair #{entry.id} deleted (#{DELETED_REASONS.fetch(entry.reason)})"
        else "[DELETED] #{name}: state directory that no pair names deleted"
        end
        kept = quiet ? [] : kept_lines(name, entry)
        line ? [line, *kept] : kept
      end
    end

    def self.kept_lines(name, entry)
      name = name.dup.force_encoding(Encoding::UTF_8)
      entry.kept.map do |path|
        "[KEPT] #{name}: #{path}: deleted in the hub by the last run of its pair; copy in #{entry.copy(path)}"
      end
    end

    private_class_method :kept_lines

    # +report+ answers main and dry_run.
    def self.pair_lines(report, pair, quiet)
      name = short_name(report, pair.worktree)
      lines = []
      lines << "[REGISTERED] #{name}: new pair #{pair.id}" if pair.registered && !quiet
      lines << "[PENDING] #{name}: not registered yet; wt sync will register it" if pair.would_register && !quiet
      pair.errors.each do |path, reason|
        lines << if reason == Unison::CHANGED then "[CHANGED] #{name}: #{path}: #{reason}; run 'wt sync' again"
        else "[ERROR] #{name}: #{"#{path}: " if path}#{reason}"
        end
      end
      pair.conflicts.each do |path, reason, id|
        lines << "[CONFLICT] #{name}: #{path} (#{reason})"
        next unless id

        lines << "  id: #{id}" << "  action: #{resolve_action(pair, path)}"
      end
      lines << "[PARTIAL] #{name}: other non-conflicting paths synchronized" if pair.conflicts.any? && !report.dry_run
      return lines if quiet

      pair.pending.each { |path, change| lines << "[PENDING] #{name}: #{change} #{path}" }
      if pair.outcome == "ok"
        lines << "[OK] #{name}: #{report.dry_run ? "nothing to synchronize" : "synchronization complete"}"
      end
      lines
    end

    # +report+ answers main and unregistered.
    def self.unregistered_lines(report)
      report.unregistered.flat_map do |entry|
        reasons = []
        reasons << "its shared files differ from the hub: #{entry.paths.join(", ")}" if entry.paths.any?
        reasons << "the permissions differ from the hub: #{entry.permissions.join(", ")}" if entry.permissions.any?
        ["[UNREGISTERED] #{short_name(report, entry.worktree)}: #{reasons.join("; ")}", "  action: #{attach(entry)}"]
      end
    end

    def self.unregistered_json(entry)
      {worktree: entry.worktree, paths: entry.paths, permissions: entry.permissions, action: attach(entry)}
    end

    # Below the main worktree the short name is enough; elsewhere only the full path says where.
    def self.short_name(report, worktree)
      prefix = "#{report.main}/".b
      worktree.b.start_with?(prefix) ? worktree.b.delete_prefix(prefix).force_encoding(worktree.encoding) : worktree
    end

    def self.attach(entry) = Output.attach_command(entry.worktree)

    private_class_method :attach
  end
end
