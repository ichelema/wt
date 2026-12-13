# frozen_string_literal: true

require "shellwords"

module Wt
  # The output of `wt sync`: one line per event in the format of WT_PLAN.md, section 5, or one JSON
  # document. --quiet keeps only what needs an action: conflicts, errors, worktrees to attach.
  # `wt status` uses the lines of a pair and of the worktrees to attach.
  module SyncReport
    def self.lines(report, quiet:)
      lines = report.pairs.flat_map { pair_lines(report, it, quiet) }
      lines.concat(unregistered_lines(report))
      unless quiet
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
            conflicts: pair.conflicts.map { |path, reason| {path:, reason:} },
            errors: pair.errors.map { |path, reason| {path:, reason:} },
            pending: pair.pending.map { |path, change| {path:, change:} }
          }
        end,
        unregistered: report.unregistered.map { unregistered_json(it) },
        skipped: report.skipped.map { {worktree: it, reason: "missing or prunable worktree"} }
      }
    end

    # +report+ answers main and dry_run.
    def self.pair_lines(report, pair, quiet)
      name = short_name(report, pair.worktree)
      lines = []
      lines << "[REGISTERED] #{name}: new pair #{pair.id}" if pair.registered && !quiet
      lines << "[PENDING] #{name}: not registered yet; wt sync will register it" if pair.would_register && !quiet
      pair.errors.each { |path, reason| lines << "[ERROR] #{name}: #{"#{path}: " if path}#{reason}" }
      pair.conflicts.each { |path, reason| lines << "[CONFLICT] #{name}: #{path} (#{reason})" }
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

    # `wt attach` comes with phase 4 (WT_PLAN.md, section 3). A UTF-8 name is escaped by characters:
    # by bytes, "è" would become two escaped bytes that are not valid UTF-8. Only a name that is not
    # valid UTF-8 is escaped by bytes.
    def self.attach(entry)
      path = entry.worktree
      escaped = path.valid_encoding? ? Shellwords.escape(path) : Shellwords.escape(path.b).force_encoding(Encoding::UTF_8)
      "wt attach #{escaped}"
    end

    private_class_method :attach
  end
end
