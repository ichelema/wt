# frozen_string_literal: true

module Wt
  # The output of `wt status`: for every pair its last result, then the lines of the simulation as
  # `wt sync --dry-run` prints them; the worktrees to attach; the missing ones. --quiet keeps what
  # needs an action, as for `wt sync`: conflicts and errors, of the last result and of now, and the
  # worktrees to attach. A missing pair needs none: nothing can bring its worktree back.
  module StatusReport
    def self.lines(report, quiet:)
      lines = report.errors.map { "[ERROR] #{it}" }
      lines.concat(SyncReport.leftover_lines(report, quiet))
      report.entries.each do |entry|
        lines.concat(last_lines(report, entry, quiet))
        lines.concat(SyncReport.pair_lines(report, entry.live, quiet)) if entry.live
      end
      lines.concat(SyncReport.unregistered_lines(report))
      report.missing.each { lines.concat(missing_lines(report, it)) } unless quiet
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
            conflicts: (live&.conflicts || []).map { |path, reason, id| SyncReport.conflict_json(live, path, reason, id) },
            errors: (live&.errors || []).map { |path, reason| {path:, reason:} }
          }
        end,
        unregistered: report.unregistered.map { SyncReport.unregistered_json(it) },
        missing: report.missing.map { {worktree: it.worktree, id: it.id, last: last_json(it.last), orphan: it.orphan} },
        leftovers: SyncReport.leftovers_json(report.leftovers)
      }
    end

    # A worktree that a simulation would register has no pair, so no last result either; after an
    # unreadable results.json no last result is known; an entry that is not valid is an [ERROR].
    def self.last_lines(report, entry, quiet)
      return [] if entry.id.nil? || !report.results || entry.last.is_a?(Pairs::InvalidResult)

      name = SyncReport.short_name(report, entry.worktree)
      last = entry.last
      return quiet ? [] : ["[LAST] #{name}: no result yet"] if last.nil?

      (quiet ? [] : ["[LAST] #{name}: #{last.time} #{last.outcome}"]) + detail_lines(name, last)
    end

    # The errors and the conflicts of a last result, with their paths.
    def self.detail_lines(name, last)
      last.errors.map { |path, reason| "[LAST #{(reason == Unison::CHANGED) ? "CHANGED" : "ERROR"}] #{name}: #{"#{path}: " if path}#{reason}" } +
        last.conflicts.map { |path, reason| "[LAST CONFLICT] #{name}: #{path} (#{reason})" }
    end

    # The [MISSING] line, then the paths of the last result of the pair, which do not count. `wt list`
    # prints the same lines: +report+ needs only +main+ and +results+.
    def self.missing_lines(report, missing)
      name = SyncReport.short_name(report, missing.worktree)
      return ["[MISSING] #{name}: missing or prunable worktree, not registered"] if missing.id.nil?

      last = last_text(report, missing.last)
      details = (report.results && missing.last.is_a?(Pairs::Result)) ? detail_lines(name, missing.last) : []
      deletion = missing.orphan ? "; #{SyncReport::NEXT_SYNC_DELETES}" : ""
      ["[MISSING] #{name}: pair #{missing.id} has no usable worktree (removed, prunable, moved or created again); #{last}#{deletion}",
        *details]
    end

    # The last result of a pair in words, for the [MISSING] lines and the rows of `wt list`.
    def self.last_text(report, last)
      if !report.results then "last result unknown"
      elsif last.is_a?(Pairs::InvalidResult) then "last result not valid"
      elsif last then "last result #{last.time} #{last.outcome}"
      else "no result yet"
      end
    end

    def self.last_json(last)
      return unless last.is_a?(Pairs::Result)

      {
        time: last.time, outcome: last.outcome,
        conflicts: last.conflicts.map { |path, reason| {path:, reason:} },
        errors: last.errors.map { |path, reason| {path:, reason:} }
      }
    end

    private_class_method :last_lines, :detail_lines, :last_json
  end
end
