# frozen_string_literal: true

module Wt
  # The output of `wt remove`: the lines of `wt sync` for the pair, then the removal and the deletion
  # of the pair. [REMOVED] is the result of the command: --quiet keeps it. Without the lock there is
  # no synchronization to report: only the message.
  module RemoveReport
    def self.lines(report, quiet:)
      sync = report.sync or return []
      others = sync.deleted.reject { it.equal?(report.retired) }
      lines = SyncReport.lines(sync.with(deleted: others), quiet:)
      lines << "[REMOVED] #{SyncReport.short_name(sync, report.worktree)}: worktree removed" if report.removed
      lines.concat(SyncReport.deleted_lines(sync, [report.retired], quiet)) if report.retired
      lines
    end

    def self.json(report)
      (report.sync ? SyncReport.json(report.sync) : {}).merge(ok: report.code == EXIT_OK, code: report.code,
        message: report.message, worktree: report.worktree, removed: report.removed)
    end
  end
end
