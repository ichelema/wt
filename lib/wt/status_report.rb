# frozen_string_literal: true

module Wt
  # The output of `wt status`: for every pair its last result, then the lines of the simulation as
  # `wt sync --dry-run` prints them; the worktrees to attach; the missing ones. --quiet keeps what
  # needs an action, as for `wt sync`: conflicts and errors, of the last result and of now, and the
  # worktrees to attach. A missing pair needs none: nothing can bring its worktree back.
  module StatusReport
    def self.lines(report, quiet:)
      lines = report.errors.map { "[ERROR] #{it}" }
      report.entries.each do |entry|
        lines.concat(last_lines(report, entry, quiet))
        lines.concat(SyncReport.pair_lines(report, entry.live, quiet)) if entry.live
      end
      lines.concat(SyncReport.unregistered_lines(report))
      report.missing.each { lines << missing_line(report, it) } unless quiet
      lines
    end

    def self.json(report)
      {
        ok: report.code == EXIT_OK, code: report.code, message: report.message, errors: report.errors,
        pairs: report.entries.map do |entry|
          live = entry.live
          {
            worktree: entry.worktree, id: entry.id, last: last_json(entry.last),
            would_register: live ? live.would_register : false, outcome: live&.outcome,
            pending: (live&.pending || []).map { |path, change| {path:, change:} },
            conflicts: (live&.conflicts || []).map { |path, reason| {path:, reason:} },
            errors: (live&.errors || []).map { |path, reason| {path:, reason:} }
          }
        end,
        unregistered: report.unregistered.map { SyncReport.unregistered_json(it) },
        missing: report.missing.map { {worktree: it.worktree, id: it.id, last: last_json(it.last)} }
      }
    end

    # A worktree that a simulation would register has no pair, so no last result either; after an
    # unreadable results.json no last result is known; an entry that is not valid is an [ERROR].
    def self.last_lines(report, entry, quiet)
      return [] if entry.id.nil? || !report.results || entry.last.is_a?(Pairs::InvalidResult)

      name = SyncReport.short_name(report, entry.worktree)
      last = entry.last
      return quiet ? [] : ["[LAST] #{name}: no result yet"] if last.nil?

      lines = quiet ? [] : ["[LAST] #{name}: #{last.time} #{last.outcome}"]
      last.errors.each { |path, reason| lines << "[LAST ERROR] #{name}: #{"#{path}: " if path}#{reason}" }
      last.conflicts.each { |path, reason| lines << "[LAST CONFLICT] #{name}: #{path} (#{reason})" }
      lines
    end

    def self.missing_line(report, missing)
      name = SyncReport.short_name(report, missing.worktree)
      return "[MISSING] #{name}: missing or prunable worktree, not registered" if missing.id.nil?

      last = if !report.results then "last result unknown"
      elsif missing.last.is_a?(Pairs::InvalidResult) then "last result not valid"
      elsif missing.last then "last result #{missing.last.time} #{missing.last.outcome}"
      else "no result yet"
      end
      "[MISSING] #{name}: pair #{missing.id} has no usable worktree (removed, prunable or created again); #{last}"
    end

    def self.last_json(last)
      return unless last.is_a?(Pairs::Result)

      {
        time: last.time, outcome: last.outcome,
        conflicts: last.conflicts.map { |path, reason| {path:, reason:} },
        errors: last.errors.map { |path, reason| {path:, reason:} }
      }
    end

    private_class_method :last_lines, :missing_line, :last_json
  end
end
