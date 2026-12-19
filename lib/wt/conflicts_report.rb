# frozen_string_literal: true

module Wt
  # The output of `wt conflicts`: one [CONFLICT] line per open entry, or [MISSING] when its pair has
  # no usable worktree, with its id and the time it was opened; or one JSON document.
  module ConflictsReport
    def self.lines(report, quiet: false)
      lines = report.errors.map { "[ERROR] #{it}" }
      report.rows.each do |row|
        entry = row.entry
        name = SyncReport.short_name(report, entry.worktree)
        lines << if row.missing
          "[MISSING] #{name}: #{entry.path} (#{entry.kind}): pair #{entry.pair} has no usable worktree " \
            "(removed, prunable, moved or created again)"
        else
          "[CONFLICT] #{name}: #{entry.path} (#{entry.kind})"
        end
        lines << "  id: #{entry.id}" << "  opened: #{entry.opened}"
      end
      # An entry that wt cannot read may be an open conflict.
      lines << "No open conflicts" if report.rows.empty? && report.errors.empty? && !quiet
      lines
    end

    def self.json(report)
      {
        ok: report.code == EXIT_OK, code: report.code, message: report.message, errors: report.errors,
        conflicts: report.rows.map do |row|
          entry = row.entry
          {id: entry.id, pair: entry.pair, worktree: entry.worktree, path: entry.path, kind: entry.kind,
           opened: entry.opened, missing: row.missing, base: entry.base, snapshots: entry.snapshots}
        end
      }
    end
  end
end
